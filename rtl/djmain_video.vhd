-- ---------------------------------------------------------------------------
-- Final video stage
--
-- Puts the two tile layers (K056832) and the sprites (056766) side by side,
-- combines them in priority order into one picture, looks the colour up in the
-- palette and outputs RGB. The scan timing is generated here as well.
--
-- Measured from MAME 0.289:
--   512 x 384 visible, 16.000MHz dot clock (62.5ns per pixel)
--   horizontal 41.25us = 660 pixels -> 24.242kHz
--   vertical 17.2425ms = 418 lines  -> 57.99623Hz
-- So horizontal blanking is 660 - 512 = 148 pixels and vertical is
-- 418 - 384 = 34 lines. Where the sync pulses sit cannot be read out of MAME,
-- so the defaults are sensible values inside those blanking periods (and can
-- be changed through the generics).
--
-- The stacking order follows the K055555 settings: layer 0 (0x10), then
-- layer 1 (0x20), then sprites (0x28). Pixel value 0 is transparent; where
-- nothing is drawn, palette entry 0 is output. Palette indices are
--   tiles    colour(6 bits) * 16 + pixel
--   sprites  SUB2 PAL * 0x400 + colour(4 bits) * 16 + pixel
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity djmain_video is
  generic (
    H_VIS   : integer := 512;
    H_FP    : integer := 30;
    H_SYNC  : integer := 48;
    H_BP    : integer := 70;      -- 30 + 48 + 70 = 148
    V_VIS   : integer := 384;
    V_FP    : integer := 12;
    V_SYNC  : integer := 3;
    V_BP    : integer := 19;      -- 12 + 3 + 19 = 34
    CLK_DIV : integer := 6;       -- 96MHz / 16MHz
    -- Phase from reset release to the first vblank, i.e. where the line count
    -- starts. The period matches the real board either way; the phase varies
    -- from boot to boot and only matters when matching MAME instruction by
    -- instruction.
    V_START : integer := 0;
    OFF0_X  : integer := -92;
    OFF0_Y  : integer := -27;
    OFF1_X  : integer := -88;
    OFF1_Y  : integer := -27
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- writes from the CPU
    treg_addr : in  std_logic_vector(4 downto 0);
    treg_din  : in  std_logic_vector(15 downto 0);
    treg_we   : in  std_logic;

    vram_addr : in  std_logic_vector(11 downto 0);
    vram_din  : in  std_logic_vector(15 downto 0);
    vram_dout : out std_logic_vector(15 downto 0);
    vram_we   : in  std_logic;
    vram_be   : in  std_logic_vector(1 downto 0) := "11";

    obj_addr  : in  std_logic_vector(9 downto 0);
    obj_din   : in  std_logic_vector(15 downto 0);
    obj_dout  : out std_logic_vector(15 downto 0);
    obj_we    : in  std_logic;
    obj_be    : in  std_logic_vector(1 downto 0) := "11";

    pal_addr  : in  std_logic_vector(12 downto 0);
    pal_din   : in  std_logic_vector(23 downto 0);
    pal_we    : in  std_logic;
    -- Per-byte write enables (2=BB, 1=GG, 0=RR). The CPU does write single
    -- bytes, so only the changed byte is written rather than
    -- read-modify-write, which is not inferred as on-chip RAM.
    pal_be    : in  std_logic_vector(2 downto 0) := "111";

    -- K055555 SUB2 PAL: the sprite palette base, in units of 0x400
    spr_cbase : in  std_logic_vector(5 downto 0);

    -- K055555 priorities; a larger value is nearer the front. MAME sorts the
    -- three ascending and draws in that order (its djmain VIDEO_UPDATE).
    -- Measured in MAME, layer 0 is fixed at 0x10 and layer 1 at 0x20, while the
    -- sprites alternate between 0x18 and 0x28. At 0x18
    -- layer 1 comes forward, which puts the "insert coin" prompt in the demo
    -- and the song titles in the selection screen in front of the sprites.
    pri_l0    : in  std_logic_vector(7 downto 0);
    pri_l1    : in  std_logic_vector(7 downto 0);
    pri_spr   : in  std_logic_vector(7 downto 0);

    -- ROM reads, to the SDRAM arbiter
    trom_addr : out std_logic_vector(18 downto 0);
    trom_req  : out std_logic;
    trom_ack  : in  std_logic;
    trom_data : in  std_logic_vector(31 downto 0);

    srom_addr : out std_logic_vector(18 downto 0);
    srom_req  : out std_logic;
    srom_ack  : in  std_logic;
    srom_data : in  std_logic_vector(31 downto 0);

    -- video output
    ce_pix : out std_logic;
    r      : out std_logic_vector(7 downto 0);
    g      : out std_logic_vector(7 downto 0);
    b      : out std_logic_vector(7 downto 0);
    hs     : out std_logic;
    vs     : out std_logic;
    -- Lines that did not finish in time ([0] = tiles, [1] = sprites). When
    -- one is flagged, that row is not redrawn this frame and the picture
    -- flickers.
    dbg_ovf : out std_logic_vector(1 downto 0);
    hblank : out std_logic;
    vblank : out std_logic;

    -- vblank notification to the CPU
    vbl_irq : out std_logic
  );
end entity;

architecture rtl of djmain_video is

  -- Stacking order; a lower index is further back
  type ord_t is array (0 to 2) of integer range 0 to 2;
  signal ord : ord_t := (0 => 0, 1 => 1, 2 => 2);

  constant H_TOTAL : integer := H_VIS + H_FP + H_SYNC + H_BP;
  constant V_TOTAL : integer := V_VIS + V_FP + V_SYNC + V_BP;

  signal phase : integer range 0 to CLK_DIV-1 := 0;
  signal hcnt  : integer range 0 to H_TOTAL-1 := 0;
  signal vcnt  : integer range 0 to V_TOTAL-1 := V_START;
  signal pce   : std_logic := '0';               -- one clock at the start of a pixel

  signal line_start, frame_start : std_logic := '0';
  signal line_no : std_logic_vector(8 downto 0) := (others => '0');
  signal pix_x   : std_logic_vector(8 downto 0) := (others => '0');

  signal l0_color, l1_color : std_logic_vector(5 downto 0);
  signal l0_pen,   l1_pen   : std_logic_vector(3 downto 0);
  signal s_color, s_pen     : std_logic_vector(3 downto 0);
  signal t_ovf, s_ovf       : std_logic;
  signal hb_i               : std_logic;

  -- Palette: 0x4440 bytes / 4 = 4368 entries
  constant PAL_N : integer := 4368;
  -- Split by byte so this becomes block RAM: each array gets a plain write
  -- enable rather than writing part of an element.
  type pbyte_t is array (0 to PAL_N-1) of std_logic_vector(7 downto 0);
  signal pal_b0, pal_b1, pal_b2 : pbyte_t;
  signal pal_wa  : integer range 0 to PAL_N-1;
  signal pal_wen : std_logic_vector(2 downto 0);
  signal pal_idx : integer range 0 to PAL_N-1 := 0;
  signal pal_out : std_logic_vector(23 downto 0) := (others => '0');


begin

  -- -----------------------------------------------------------------
  -- scan timing
  -- -----------------------------------------------------------------
  crtc : process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        phase <= 0; hcnt <= 0; vcnt <= V_START; pce <= '0';
        line_start <= '0'; frame_start <= '0'; vbl_irq <= '0';

      else
        line_start  <= '0';
        frame_start <= '0';
        vbl_irq     <= '0';
        pce         <= '0';

        if phase = CLK_DIV-1 then
          phase <= 0;
          pce   <= '1';

          if hcnt = H_TOTAL-1 then
            hcnt <= 0;
            if vcnt = V_TOTAL-1 then vcnt <= 0; else vcnt <= vcnt + 1; end if;
          else
            hcnt <= hcnt + 1;
          end if;
        else
          phase <= phase + 1;
        end if;

        -- at the start of a line, ask for the next one to be built
        if phase = 0 and hcnt = 0 then
          if vcnt < V_VIS then
            -- The drawing cores swap banks on every line_start: one line is
            -- displayed while the next is drawn into the other bank, so at the
            -- start of line y we ask for y+1. The last line (y = V_VIS-1)
            -- still needs the swap; skipping it leaves the bottom row showing
            -- the previous line.
            if vcnt = V_VIS - 1 then
              line_no <= (others => '0');
            else
              line_no <= std_logic_vector(to_unsigned(vcnt + 1, 9));
            end if;
            line_start <= '1';
          elsif vcnt = V_VIS then
            -- entering vblank; prepare the next frame
            frame_start <= '1';
            vbl_irq     <= '1';
          elsif vcnt = V_TOTAL-1 then
            -- on the last line, build line 0 ready for the next frame
            line_no    <= (others => '0');
            line_start <= '1';
          end if;
        end if;
      end if;
    end if;
  end process;

  dbg_ovf <= s_ovf & t_ovf;

  -- Outside the visible span; used to clear the sprite line buffer
  hb_i <= '1' when hcnt >= H_VIS else '0';

  pix_x <= std_logic_vector(to_unsigned(hcnt, 9)) when hcnt < H_VIS
           else (others => '0');

  -- -----------------------------------------------------------------
  -- the drawing cores
  -- -----------------------------------------------------------------
  tile : entity work.k056832
    generic map (OFF0_X => OFF0_X, OFF0_Y => OFF0_Y,
                 OFF1_X => OFF1_X, OFF1_Y => OFF1_Y)
    port map (
      clk => clk, reset => reset,
      reg_addr => treg_addr, reg_din => treg_din, reg_we => treg_we,
      vram_addr => vram_addr, vram_din => vram_din, vram_dout => vram_dout,
      vram_we => vram_we, vram_be => vram_be,
      rom_addr => trom_addr, rom_req => trom_req, rom_ack => trom_ack,
      rom_data => trom_data,
      line_start => line_start, line_no => line_no, line_busy => open,
      ovf => t_ovf,
      pix_x => pix_x,
      l0_color => l0_color, l0_pen => l0_pen,
      l1_color => l1_color, l1_pen => l1_pen
    );

  spr : entity work.k056766
    port map (
      clk => clk, reset => reset,
      obj_addr => obj_addr, obj_din => obj_din, obj_dout => obj_dout,
      obj_we => obj_we, obj_be => obj_be,
      rom_addr => srom_addr, rom_req => srom_req, rom_ack => srom_ack,
      rom_data => srom_data,
      frame_start => frame_start,
      line_start => line_start, line_no => line_no, line_busy => open,
      ovf => s_ovf,
      pix_x => pix_x, hb => hb_i, s_color => s_color, s_pen => s_pen
    );

  -- -----------------------------------------------------------------
  -- Palette RAM, kept to one write port and one read port so it is inferred
  -- as block RAM
  -- -----------------------------------------------------------------
  pal_wa  <= to_integer(unsigned(pal_addr))
             when to_integer(unsigned(pal_addr)) < PAL_N else 0;
  pal_wen <= pal_be when pal_we = '1' and to_integer(unsigned(pal_addr)) < PAL_N
             else "000";

  palram_proc : process (clk)
  begin
    if rising_edge(clk) then
      if pal_wen(0) = '1' then pal_b0(pal_wa) <= pal_din( 7 downto  0); end if;
      if pal_wen(1) = '1' then pal_b1(pal_wa) <= pal_din(15 downto  8); end if;
      if pal_wen(2) = '1' then pal_b2(pal_wa) <= pal_din(23 downto 16); end if;
      -- Read every clock. pal_idx only changes at phase=2, so the value used
      -- at phase=4 is the colour selected at phase=2.
      pal_out <= pal_b2(pal_idx) & pal_b1(pal_idx) & pal_b0(pal_idx);
    end if;
  end process;

  -- -----------------------------------------------------------------
  -- compositing and palette lookup
  -- -----------------------------------------------------------------
  -- Work out the stacking order: ord(0) is furthest back, ord(2) nearest the
  -- front, and the values are 0 = layer 0, 1 = layer 1, 2 = sprites. On a tie
  -- the order stays the same as MAME's stable sort (layer 0, layer 1,
  -- sprites).
  ordering : process (clk)
    variable p0, p1, p2 : unsigned(7 downto 0);
  begin
    if rising_edge(clk) then
      p0 := unsigned(pri_l0);
      p1 := unsigned(pri_l1);
      p2 := unsigned(pri_spr);
      if p0 > p1 then
        if p1 > p2 then                   -- p0 > p1 > p2
          ord <= (0 => 2, 1 => 1, 2 => 0);
        elsif p0 > p2 then                -- p0 > p2 >= p1
          ord <= (0 => 1, 1 => 2, 2 => 0);
        else                              -- p2 >= p0 > p1
          ord <= (0 => 1, 1 => 0, 2 => 2);
        end if;
      else
        if p0 > p2 then                   -- p1 >= p0 > p2
          ord <= (0 => 2, 1 => 0, 2 => 1);
        elsif p1 > p2 then                -- p1 > p2 >= p0
          ord <= (0 => 0, 1 => 2, 2 => 1);
        else                              -- p2 >= p1 >= p0
          ord <= (0 => 0, 1 => 1, 2 => 2);
        end if;
      end if;
    end if;
  end process;

  mix : process (clk)
    variable idx : integer range 0 to PAL_N-1;
    variable v, v0, v1, v_sp : unsigned(15 downto 0);
    variable o0, o1, o_sp    : boolean;
  begin
    if rising_edge(clk) then
      -- The drawing cores' outputs settle two clocks after pix_x is driven.
      -- A pixel lasts CLK_DIV clocks, so sampling mid-pixel is fine.
      if phase = 2 then
        -- Build each layer's palette index by concatenating bits rather than
        -- multiplying and adding, which would create three adders and miss
        -- timing at 96MHz.
        --   tiles   ... colour(6) * 16   + pixel(4)
        --   sprites ... base(6) * 1024 + colour(4) * 16 + pixel(4)
        -- The base is weighted 1024, so leave two bits between it and colour.
        v0   := to_unsigned(0, 6) & unsigned(l0_color) & unsigned(l0_pen);
        v1   := to_unsigned(0, 6) & unsigned(l1_color) & unsigned(l1_pen);
        v_sp := unsigned(spr_cbase) & "00" & unsigned(s_color) & unsigned(s_pen);
        -- is there anything drawn here, per layer
        o0   := l0_pen /= "0000";
        o1   := l1_pen /= "0000";
        o_sp := s_pen  /= "0000";

        -- Take the first non-transparent pixel from the front. Which layer is
        -- in front comes from the K055555 priorities (ord is produced every
        -- clock elsewhere; ord(2) is the frontmost).
        v := (others => '0');             -- background
        for k in 0 to 2 loop              -- overwrite from back to front
          case ord(k) is
            when 2      => if o_sp then v := v_sp; end if;
            when 1      => if o1 then v := v1; end if;
            when others => if o0 then v := v0; end if;
          end case;
        end loop;
        idx := to_integer(v);
        if idx >= PAL_N then idx := 0; end if;
        pal_idx <= idx;
      end if;

      if phase = 4 then
        -- The palette holds 00 BB GG RR in the low 24 bits of a 32-bit word
        r <= pal_out(7 downto 0);
        g <= pal_out(15 downto 8);
        b <= pal_out(23 downto 16);
      end if;

      -- Settle the sync signals at the same point as the colour (phase = 4);
      -- moving it shifts the picture one pixel sideways. Quartus does not
      -- accept a conditional assignment (x <= a when c else b) inside a
      -- process, so these are if statements.
      if phase = 4 then
        if hcnt >= H_VIS + H_FP and hcnt < H_VIS + H_FP + H_SYNC then
          hs <= '1';
        else
          hs <= '0';
        end if;
        if vcnt >= V_VIS + V_FP and vcnt < V_VIS + V_FP + V_SYNC then
          vs <= '1';
        else
          vs <= '0';
        end if;
        if hcnt < H_VIS then hblank <= '0'; else hblank <= '1'; end if;
        if vcnt < V_VIS then vblank <= '0'; else vblank <= '1'; end if;
      end if;
    end if;
  end process;

  ce_pix <= pce;

end architecture;
