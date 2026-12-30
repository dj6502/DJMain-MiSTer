-- ---------------------------------------------------------------------------
-- Konami K056832  tile background (only what DJMain uses)
--
-- Implemented from MAME's konamiic.c as the specification. The algorithm
-- reproduces MAME's bm2ndmix screen on all 196,608 pixels.
--
-- What bm2ndmix uses, as measured in MAME:
--   Two layers: layer 0 on pages {0,4}, layer 1 on pages {1,5}
--   One page = 64x32 tiles = 512x256 pixels; a tile entry is 2 words
--   (attribute, code)
--   Tiles are 8x8, 4bpp, 32 bytes. Scrolling is XY only.
--   Attribute bits 0-5 are the colour, bits 6-7 flip.
--   Bits 8-9 are tile code bits 16-17, for a tile ROM of up to 8MB. The stock
--   ROMs are 2MB; in MAME their games leave the bits 0 from boot into the first
--   screens of a game.
--   Palette index = colour * 16 + pixel value
--
-- Not implemented (unused by DJMain):
--   line / row scroll     ... reg5 always selects XY scroll
--   512x1 tile mode       ... reg4 always selects 8x8
--   whole-screen flip     ... reg0 bits 4-5 are always 0
--   3-page configurations ... only powers of two (1/2/4) are handled
--
-- Drawing is per scanline: while one line is displayed the next is built into a
-- line buffer. That is 2 layers x 65 tiles of reads per line.
--
-- A line has to be built within the 3,960 clocks one line is displayed, while
-- the ROM reads share the SDRAM with the CPU and sound. So the eight pixels of
-- a tile are written while the next tile is read, and the next tile's VRAM
-- entry is read while the ROM read is outstanding.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity k056832 is
  generic (
    -- Per-layer display offsets, as applied by djmain_video.c. Using the
    -- register values as-is puts the picture in the wrong place, so match MAME.
    OFF0_X : integer := -92;
    OFF0_Y : integer := -27;
    OFF1_X : integer := -88;
    OFF1_Y : integer := -27
  );
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;

    -- CPU: registers 0x00-0x1F, numbered in 16-bit words
    reg_addr   : in  std_logic_vector(4 downto 0);
    reg_din    : in  std_logic_vector(15 downto 0);
    reg_we     : in  std_logic;

    -- CPU: the VRAM window at 0xC00000-0xC01FFF; register 0x19 picks the page
    vram_addr  : in  std_logic_vector(11 downto 0);
    vram_din   : in  std_logic_vector(15 downto 0);
    vram_dout  : out std_logic_vector(15 downto 0);
    vram_we    : in  std_logic;
    -- Byte enables: bit 1 = high byte, bit 0 = low. The CPU does write bytes.
    vram_be    : in  std_logic_vector(1 downto 0) := "11";

    -- Tile ROM in the external SDRAM, read 32 bits at a time
    rom_addr   : out std_logic_vector(20 downto 0);
    rom_req    : out std_logic;
    rom_ack    : in  std_logic;
    rom_data   : in  std_logic_vector(31 downto 0);

    -- video
    line_start : in  std_logic;                     -- one clock at the start of the line to build
    line_no    : in  std_logic_vector(8 downto 0);  -- that line's number, 0-383
    line_busy  : out std_logic;                     -- still building
    ovf        : out std_logic;                     -- did not finish in time
    pix_x      : in  std_logic_vector(8 downto 0);  -- pixel being displayed, 0-511
    l0_color   : out std_logic_vector(5 downto 0);
    l0_pen     : out std_logic_vector(3 downto 0);
    l1_color   : out std_logic_vector(5 downto 0);
    l1_pen     : out std_logic_vector(3 downto 0)
  );
end entity;

architecture rtl of k056832 is

  -- registers
  type reg_t is array (0 to 31) of std_logic_vector(15 downto 0);
  signal regs : reg_t := (others => (others => '0'));

  -- VRAM: 16 pages of 4096 words
  -- Shaped so it is inferred as block RAM. Two rules to respect:
  --   1. One read port per block. Both the CPU and the drawing side need one,
  --      so the contents are kept twice and each copy has a single reader.
  --   2. Byte writes need the high and low bytes in separate arrays, each with
  --      a plain write enable (writing part of an array element is not
  --      inferred as RAM).
  -- That comes to four arrays of 65536 x 8 bits.
  type vbyte_t is array (0 to 65535) of std_logic_vector(7 downto 0);
  signal vram_ch, vram_cl : vbyte_t;   -- copy read by the CPU (high / low)
  signal vram_vh, vram_vl : vbyte_t;   -- copy read while drawing (high / low)
  signal vram_ca : integer range 0 to 65535;
  signal vram_ra : integer range 0 to 65535;
  signal v_we_h, v_we_l : std_logic;
  signal cpu_page : unsigned(3 downto 0) := (others => '0');

  -- Line buffer: top 6 bits are the colour, low 4 the pixel value. Each layer
  -- has two banks, alternating between the one being built and the one shown.
  type lbuf_t is array (0 to 1023) of std_logic_vector(9 downto 0);
  signal lbuf0, lbuf1 : lbuf_t;
  signal wr_bank : std_logic := '0';

  -- Keep the line buffer's reads and writes in one process. Split across two
  -- processes the tool sometimes fails to infer on-chip RAM, and a pile of
  -- registers wastes about 20,000 of them.
  signal lb_ra  : integer range 0 to 1023 := 0;
  signal lb_wa  : integer range 0 to 1023 := 0;
  signal lb_wd  : std_logic_vector(9 downto 0) := (others => '0');
  signal lb_we0, lb_we1 : std_logic := '0';
  signal lb_q0, lb_q1   : std_logic_vector(9 downto 0) := (others => '0');

  type state_t is (ST_IDLE, ST_SETUP, ST_TILE_A, ST_TILE_A2, ST_TILE_B, ST_ROM_REQ,
                   ST_ROM_REQN, ST_ROM_WAIT, ST_HAND, ST_NEXT_TILE, ST_NEXT_LAYER, ST_DRAIN);
  signal state : state_t := ST_IDLE;
  signal ovf_i : std_logic := '0';

  signal cur_layer : integer range 0 to 1 := 0;
  signal rowstart  : unsigned(1 downto 0) := (others => '0');
  signal colstart  : unsigned(1 downto 0) := (others => '0');
  signal wmask     : unsigned(11 downto 0) := (others => '0');
  signal page_row  : unsigned(1 downto 0) := (others => '0');
  signal ty        : unsigned(4 downto 0) := (others => '0');
  signal fy        : unsigned(2 downto 0) := (others => '0');
  signal mx        : unsigned(11 downto 0) := (others => '0');
  signal scr_x     : signed(10 downto 0) := (others => '0');
  signal attr      : std_logic_vector(15 downto 0) := (others => '0');
  signal code      : std_logic_vector(15 downto 0) := (others => '0');
  signal romw      : std_logic_vector(31 downto 0) := (others => '0');

  -- The pixel writer: one tile handed over by the fetch side, written a pixel
  -- a clock. Everything it needs is copied, since the fetch side moves on.
  signal pw_busy   : std_logic := '0';
  signal pw_romw   : std_logic_vector(31 downto 0) := (others => '0');
  signal pw_col    : std_logic_vector(5 downto 0) := (others => '0');
  signal pw_flipx  : std_logic := '0';
  signal pw_x      : signed(10 downto 0) := (others => '0');
  signal pw_layer  : integer range 0 to 1 := 0;
  signal px_i      : integer range 0 to 7 := 0;

  -- The next tile's VRAM entry, read ahead: steps 0-3, 4 = ready, 5 = none
  signal la_step   : integer range 0 to 5 := 5;
  signal nattr     : std_logic_vector(15 downto 0) := (others => '0');
  signal mx_n      : unsigned(11 downto 0);
  signal flipovr   : std_logic_vector(1 downto 0) := (others => '0');

  signal v_raddr   : unsigned(15 downto 0) := (others => '0');
  signal v_rdata   : std_logic_vector(15 downto 0) := (others => '0');
  signal w_addr    : unsigned(20 downto 0) := (others => '0');
  signal w_req     : std_logic := '0';

  -- page = ((rowstart + row) & 3) * 4 + ((colstart + col) & 3)
  function page_of(rs, r, cs, c : unsigned(1 downto 0)) return unsigned is
    variable p : unsigned(3 downto 0);
  begin
    p(3 downto 2) := rs + r;
    p(1 downto 0) := cs + c;
    return p;
  end function;

begin

  rom_addr  <= std_logic_vector(w_addr);
  rom_req   <= w_req;
  mx_n      <= (mx + 8) and wmask;
  line_busy <= '0' when state = ST_IDLE else '1';
  ovf       <= ovf_i;

  -- -------------------------------------------------------------------
  -- VRAM: two ports, the CPU's (through the window) and the drawing side's
  -- -------------------------------------------------------------------
  vram_ca <= to_integer(cpu_page) * 4096 + to_integer(unsigned(vram_addr));
  vram_ra <= to_integer(v_raddr);
  v_we_h  <= vram_we and vram_be(1);
  v_we_l  <= vram_we and vram_be(0);

  vram_proc : process (clk)
  begin
    if rising_edge(clk) then
      if v_we_h = '1' then
        vram_ch(vram_ca) <= vram_din(15 downto 8);
        vram_vh(vram_ca) <= vram_din(15 downto 8);
      end if;
      if v_we_l = '1' then
        vram_cl(vram_ca) <= vram_din( 7 downto 0);
        vram_vl(vram_ca) <= vram_din( 7 downto 0);
      end if;
      vram_dout <= vram_ch(vram_ca) & vram_cl(vram_ca);
      v_rdata   <= vram_vh(vram_ra) & vram_vl(vram_ra);
    end if;
  end process;

  -- -------------------------------------------------------------------
  -- display side: reading the line buffer
  -- -------------------------------------------------------------------
  -- The read address comes straight from pix_x; the output settles one clock
  -- later.
  lb_ra <= to_integer(not wr_bank & unsigned(pix_x));

  lbuf_ram : process (clk)
  begin
    if rising_edge(clk) then
      if lb_we0 = '1' then lbuf0(lb_wa) <= lb_wd; end if;
      if lb_we1 = '1' then lbuf1(lb_wa) <= lb_wd; end if;
      lb_q0 <= lbuf0(lb_ra);
      lb_q1 <= lbuf1(lb_ra);
    end if;
  end process;

  l0_color <= lb_q0(9 downto 4);
  l0_pen   <= lb_q0(3 downto 0);
  l1_color <= lb_q1(9 downto 4);
  l1_pen   <= lb_q1(3 downto 0);

  -- -------------------------------------------------------------------
  -- register writes and drawing
  -- -------------------------------------------------------------------
  main : process (clk)
    variable l       : integer;
    variable rs      : std_logic_vector(1 downto 0);
    variable dyv     : signed(16 downto 0);
    variable dxv     : signed(16 downto 0);
    variable sy      : unsigned(11 downto 0);
    variable sx      : unsigned(11 downto 0);
    variable my      : unsigned(11 downto 0);
    variable pg      : unsigned(3 downto 0);
    variable fyv     : unsigned(2 downto 0);
    variable bx      : integer;
    variable pen     : std_logic_vector(3 downto 0);
    variable sxi     : integer;
    variable flip    : std_logic_vector(1 downto 0);
    variable c       : std_logic_vector(15 downto 0);
  begin
    if rising_edge(clk) then
      lb_we0 <= '0';
      lb_we1 <= '0';
      -- flag it if the next line starts before drawing finished
      ovf_i <= '0';
      if line_start = '1' and state /= ST_IDLE then ovf_i <= '1'; end if;
      if reset = '1' then
        state   <= ST_IDLE;
        regs    <= (others => (others => '0'));
        w_req   <= '0';
        wr_bank <= '0';
        pw_busy <= '0';

      else
        if reg_we = '1' then
          regs(to_integer(unsigned(reg_addr))) <= reg_din;
        end if;
        -- Register 0x19 picks the VRAM page the CPU sees:
        --   low 2 bits = column, bits 3-4 = row
        cpu_page(1 downto 0) <= unsigned(regs(16#19#)(1 downto 0));
        cpu_page(3 downto 2) <= unsigned(regs(16#19#)(4 downto 3));

        if pw_busy = '1' then
          if pw_flipx = '1' then sxi := 7 - px_i; else sxi := px_i; end if;
          -- The four planes are ordered as in MAME's charlayout4dj: plane 0
          -- is the most significant. plane0=byte3, plane1=byte1,
          -- plane2=byte2, plane3=byte0 (within the big-endian 32-bit word).
          pen := pw_romw(7 - sxi) & pw_romw(23 - sxi) & pw_romw(15 - sxi) & pw_romw(31 - sxi);
          bx  := to_integer(pw_x) + px_i;
          if bx >= 0 and bx < 512 then
            lb_wa <= to_integer(wr_bank & to_unsigned(bx, 9));
            lb_wd <= pw_col & pen;
            if pw_layer = 0 then lb_we0 <= '1'; else lb_we1 <= '1'; end if;
          end if;
          if px_i = 7 then
            pw_busy <= '0';
          else
            px_i <= px_i + 1;
          end if;
        end if;

        if (state = ST_ROM_WAIT or state = ST_HAND) and la_step < 4 then
          case la_step is
            when 0 =>
              pg := page_of(rowstart, page_row, colstart, mx_n(10 downto 9));
              v_raddr <= unsigned(pg) & ty & mx_n(8 downto 3) & '0';
            when 1 => v_raddr <= v_raddr or x"0001";
            when 2 => nattr <= v_rdata;
            when others => code <= v_rdata;
          end case;
          la_step <= la_step + 1;
        end if;

        case state is

          when ST_IDLE =>
            if line_start = '1' then
              wr_bank   <= not wr_bank;
              cur_layer <= 0;
              state     <= ST_SETUP;
            end if;

          when ST_SETUP =>
            l := cur_layer;
            -- page layout
            rowstart <= unsigned(regs(8 + l)(4 downto 3));
            colstart <= unsigned(regs(16#C# + l)(4 downto 3));
            rs := regs(16#C# + l)(1 downto 0);
            case rs is
              when "00"   => wmask <= x"1FF";     -- 1 page (512 pixels)
              when "01"   => wmask <= x"3FF";
              when others => wmask <= x"7FF";
            end case;
            flipovr <= regs(1)(l*2+1 downto l*2);

            -- Vertical scroll: subtract the display offset, then wrap
            dyv := resize(signed(regs(16#10# + l)), 17);
            if l = 0 then dyv := dyv - OFF0_Y; else dyv := dyv - OFF1_Y; end if;
            -- horizontal scroll
            dxv := resize(signed(regs(16#14# + l)), 17);
            if l = 0 then dxv := dxv - OFF0_X; else dxv := dxv - OFF1_X; end if;

            -- the wrap is a power of two, so a bit mask is enough
            if rs = "00" then
              sx := unsigned(dxv(11 downto 0)) and x"1FF";
            elsif rs = "01" then
              sx := unsigned(dxv(11 downto 0)) and x"3FF";
            else
              sx := unsigned(dxv(11 downto 0)) and x"7FF";
            end if;
            rs := regs(8 + l)(1 downto 0);
            if rs = "00" then
              sy := unsigned(dyv(11 downto 0)) and x"0FF";
            elsif rs = "01" then
              sy := unsigned(dyv(11 downto 0)) and x"1FF";
            else
              sy := unsigned(dyv(11 downto 0)) and x"3FF";
            end if;

            my := sy + resize(unsigned(line_no), 12);
            if rs = "00" then
              my := my and x"0FF";
            elsif rs = "01" then
              my := my and x"1FF";
            else
              my := my and x"3FF";
            end if;
            page_row <= my(9 downto 8);
            ty       <= my(7 downto 3);
            fy       <= my(2 downto 0);

            -- the first tile starts at the position rounded down to a tile
            mx     <= sx and x"FF8";
            scr_x  <= -signed(resize(sx(2 downto 0), 11));
            state  <= ST_TILE_A;

          -- VRAM takes a clock to read: drive the address, then wait one
          when ST_TILE_A =>
            pg := page_of(rowstart, page_row, colstart, mx(10 downto 9));
            v_raddr <= unsigned(pg) & ty & mx(8 downto 3) & '0';
            state   <= ST_TILE_A2;

          when ST_TILE_A2 =>
            v_raddr <= v_raddr or x"0001";   -- now address the code word
            state   <= ST_TILE_B;

          when ST_TILE_B =>
            attr  <= v_rdata;                -- the attribute settles here
            state <= ST_ROM_REQ;

          -- ST_ROM_REQ takes the code from VRAM, ST_ROM_REQN from the read-ahead
          when ST_ROM_REQ | ST_ROM_REQN =>
            if state = ST_ROM_REQ then c := v_rdata; else c := code; end if;
            -- a vertical flip mirrors the row within the tile
            flip := flipovr and attr(7 downto 6);
            if flip(1) = '1' then fyv := not fy; else fyv := fy; end if;
            w_addr <= unsigned(attr(9 downto 8)) & unsigned(c) & "000" or resize(fyv, 21);
            w_req  <= '1';
            if scr_x + 8 < 512 then la_step <= 0; else la_step <= 5; end if;
            state  <= ST_ROM_WAIT;

          when ST_ROM_WAIT =>
            if rom_ack = '1' then
              romw  <= rom_data;
              w_req <= '0';
              state <= ST_HAND;
            end if;

          -- hand the tile to the pixel writer once it has finished the last
          when ST_HAND =>
            if pw_busy = '0' or px_i = 7 then
              flip     := flipovr and attr(7 downto 6);
              pw_romw  <= romw;
              pw_col   <= attr(5 downto 0);
              pw_flipx <= flip(0);
              pw_x     <= scr_x;
              pw_layer <= cur_layer;
              px_i     <= 0;
              pw_busy  <= '1';
              state    <= ST_NEXT_TILE;
            end if;

          when ST_NEXT_TILE =>
            scr_x <= scr_x + 8;
            mx    <= (mx + 8) and wmask;
            if scr_x + 8 >= 512 then
              state <= ST_NEXT_LAYER;
            elsif la_step = 4 then
              attr  <= nattr;
              state <= ST_ROM_REQN;
            else
              state <= ST_TILE_A;
            end if;

          when ST_NEXT_LAYER =>
            if cur_layer = 0 then
              cur_layer <= 1;
              state     <= ST_SETUP;
            else
              state <= ST_DRAIN;
            end if;

          -- the line is done once the last tile's pixels are written
          when ST_DRAIN =>
            if pw_busy = '0' then
              state <= ST_IDLE;
            end if;

        end case;
      end if;
    end if;
  end process;

end architecture;
