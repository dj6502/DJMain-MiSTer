-- ---------------------------------------------------------------------------
-- Konami 056766  sprites (only what DJMain uses)
--
-- Implemented from MAME's djmain_video.c as the specification. The algorithm
-- reproduces MAME's screen pixel for pixel.
--
-- What DJMain uses, as measured in MAME over 638 frames:
--   at most 72 sprites at once, at most 512 drawn pixels per scanline
--   all four sizes are used: 16x16, 32x32, 64x64, 128x128
--   only 4% of sprites are scaled; the rest are 1:1 and skip the division
--
-- Drawing is per scanline. Priority slots are walked from 127 down to 0, so
-- what is drawn later ends up on top (the same order MAME draws in).
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity k056766 is
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;

    -- CPU: object RAM at 0x801000-0x8017FF, 1024 words of 16 bits
    obj_addr   : in  std_logic_vector(9 downto 0);
    obj_din    : in  std_logic_vector(15 downto 0);
    obj_dout   : out std_logic_vector(15 downto 0);
    obj_we     : in  std_logic;
    -- byte enables: bit 1 = high, bit 0 = low
    obj_be     : in  std_logic_vector(1 downto 0) := "11";

    -- sprite ROM in the external SDRAM, read 32 bits at a time
    rom_addr   : out std_logic_vector(19 downto 0);   -- 4MB: codes 0x4000-0x7FFF too
    rom_req    : out std_logic;
    rom_ack    : in  std_logic;
    rom_data   : in  std_logic_vector(31 downto 0);

    -- video
    frame_start : in  std_logic;
    line_start  : in  std_logic;
    line_no     : in  std_logic_vector(8 downto 0);
    line_busy   : out std_logic;
    -- Pulses for one clock when a line could not be drawn within its scanline
    -- and the next line_start was missed. That row is not redrawn this frame,
    -- so the picture flickers.
    ovf         : out std_logic;
    pix_x       : in  std_logic_vector(8 downto 0);
    -- High during horizontal blanking; used to clear pixels already displayed
    -- (see clr_a below).
    hb          : in  std_logic;
    s_color     : out std_logic_vector(3 downto 0);
    s_pen       : out std_logic_vector(3 downto 0)
  );
end entity;

architecture rtl of k056766 is

  -- Shaped so it is inferred as block RAM: two read ports are needed (CPU and
  -- drawing), so the contents are kept twice, and byte writes put the high and
  -- low bytes in separate arrays.
  type obyte_t is array (0 to 1023) of std_logic_vector(7 downto 0);
  -- Two copies of the object RAM:
  --   oram_c* ... what the CPU reads and writes; changes at any time
  --   oram_o* ... what drawing sees; the c copy is snapshotted into it at the
  --               start of vertical blanking
  -- The game does not fit its object RAM writes into vertical blanking (34
  -- lines): it keeps writing until around display lines 40-100. Reading it
  -- live per scanline makes the top and bottom of the screen see different
  -- sprite tables and breaks up the note lanes. MAME (draw_sprites in
  -- djmain_video.c) draws a whole frame from the object RAM as of one
  -- instant, so a frozen copy is used here too.
  signal oram_ch, oram_cl : obyte_t;   -- CPU copy
  signal oram_oh, oram_ol : obyte_t;   -- drawing copy, snapshotted in vblank
  signal oram_ca : integer range 0 to 1023;
  signal oram_ra : integer range 0 to 1023;
  signal o_we_h, o_we_l : std_logic;
  signal o_raddr : unsigned(9 downto 0) := (others => '0');
  signal o_rdata : std_logic_vector(15 downto 0) := (others => '0');

  -- The snapshot: read the c copy at cp_ra, write it to cp_wa one clock later
  signal cp_ra : unsigned(10 downto 0) := (others => '0');
  signal cp_wa : integer range 0 to 1023 := 0;
  signal cp_we : std_logic := '0';
  signal cp_h, cp_l : std_logic_vector(7 downto 0) := (others => '0');

  -- Guards against missing the vblank strobe: if it arrives mid-draw it is
  -- remembered, and the snapshot and sort happen at the first idle moment.
  signal fs_pend : std_logic := '0';

  -- Priority slot -> sprite number (bit 7 = valid); rebuilt at the frame start
  type ord_t is array (0 to 127) of std_logic_vector(7 downto 0);
  signal ord : ord_t := (others => (others => '0'));

  -- Sprite line buffer (two banks): top 4 bits are the colour, low 4 the pixel
  -- value. Reads and writes stay in one process; split across two the tool can
  -- fail to infer on-chip RAM.
  type sbuf_t is array (0 to 1023) of std_logic_vector(7 downto 0);
  signal sbuf : sbuf_t := (others => (others => '0'));
  signal sb_ra : integer range 0 to 1023 := 0;
  signal sb_wa : integer range 0 to 1023 := 0;
  signal sb_wd : std_logic_vector(7 downto 0) := (others => '0');
  signal sb_we : std_logic := '0';
  signal sb_q  : std_logic_vector(7 downto 0) := (others => '0');
  -- How far clearing has got. Wiping the buffer at the start of a line costs
  -- 512 clocks, 13% of the 3960-clock budget per scanline. Instead it is
  -- cleared one entry at a time on clocks where drawing is not writing a
  -- pixel. What is cleared is the bank being displayed, so by the time drawing
  -- moves to that bank it is already empty. A condition keeps clearing from
  -- running ahead of the scan.
  signal clr_a  : unsigned(9 downto 0) := (others => '0');
  signal clr_go : std_logic;
  signal wr_bank : std_logic := '0';

  type state_t is (
    ST_IDLE, ST_COPY, ST_COPY_END, ST_CLR_ORD, ST_SCAN0, ST_SCAN1, ST_SCAN1B, ST_SCAN2,
    ST_NEXT_PRI, ST_RD0, ST_RD1, ST_RD2, ST_RD3, ST_RD4, ST_RD5,
    ST_SCALE_X, ST_XDONE, ST_SCALE_Y, ST_YDONE, ST_ORIGIN, ST_RANGE,
    ST_CY_TEST, ST_TY, ST_TYDONE, ST_CX_CALC, ST_CELL, ST_ROMA_W, ST_ROMB_W,
    ST_PIX, ST_PIX_ADJ, ST_NEXT_CX, ST_NEXT_SPR
  );
  signal state : state_t := ST_IDLE;
  signal ovf_i : std_logic := '0';

  signal idx   : integer range 0 to 127 := 0;
  signal pri   : integer range 0 to 127 := 0;
  signal spr   : unsigned(6 downto 0) := (others => '0');
  signal code  : std_logic_vector(15 downto 0) := (others => '0');
  signal flags : std_logic_vector(15 downto 0) := (others => '0');
  signal hiw   : std_logic_vector(15 downto 0) := (others => '0');
  signal oxr   : signed(16 downto 0) := (others => '0');
  signal oyr   : signed(16 downto 0) := (others => '0');
  signal xs    : unsigned(15 downto 0) := (others => '0');
  signal ys    : unsigned(15 downto 0) := (others => '0');
  signal xsc   : unsigned(23 downto 0) := (others => '0');
  signal ysc   : unsigned(23 downto 0) := (others => '0');
  signal ssize : integer range 1 to 8 := 1;
  signal slog  : integer range 0 to 3 := 0;   -- log2 of ssize
  signal color : std_logic_vector(3 downto 0) := (others => '0');
  signal flipx, flipy : std_logic := '0';
  signal cy, cx : integer range 0 to 7 := 0;
  signal sy    : signed(16 downto 0) := (others => '0');
  signal zh    : integer range 0 to 4095 := 0;
  signal sx    : signed(16 downto 0) := (others => '0');
  signal zw    : integer range 0 to 4095 := 0;
  signal ty    : integer range 0 to 15 := 0;
  signal tx    : integer range 0 to 15 := 0;
  signal acc   : integer range 0 to 8191 := 0;
  signal px    : integer range 0 to 4095 := 0;
  signal romA, romB : std_logic_vector(31 downto 0) := (others => '0');
  signal w_addr : unsigned(19 downto 0) := (others => '0');
  signal w_req  : std_logic := '0';

  -- 32/32 divider; not used when the scale is 1:1
  signal div_n, div_d, div_q, div_r : unsigned(31 downto 0) := (others => '0');
  signal div_i   : integer range 0 to 31 := 0;
  signal div_run : std_logic := '0';

  -- cell ordering (xoffset / yoffset in djmain_video.c)
  type off_t is array (0 to 7) of integer;
  constant XOFF : off_t := (0, 1, 4, 5, 16, 17, 20, 21);
  constant YOFF : off_t := (0, 2, 8, 10, 32, 34, 40, 42);

  -- 16x16, 4bpp, 128 bytes per tile. A row spans two 32-bit words; even pixels
  -- are in the low nibble, odd pixels in the high nibble.
  function sprpen(wa, wb : std_logic_vector(31 downto 0); x : integer)
    return std_logic_vector is
    variable w : std_logic_vector(31 downto 0);
    variable b : std_logic_vector(7 downto 0);
    variable i : integer;
  begin
    if x < 8 then w := wa; i := x; else w := wb; i := x - 8; end if;
    if    i / 2 = 0 then b := w(31 downto 24);
    elsif i / 2 = 1 then b := w(23 downto 16);
    elsif i / 2 = 2 then b := w(15 downto  8);
    else                 b := w( 7 downto  0);
    end if;
    if (i mod 2) = 0 then return b(3 downto 0); else return b(7 downto 4); end if;
  end function;

begin

  rom_addr  <= std_logic_vector(w_addr);
  rom_req   <= w_req;
  line_busy <= '0' when state = ST_IDLE else '1';
  ovf       <= ovf_i;

  oram_ca <= to_integer(unsigned(obj_addr));
  oram_ra <= to_integer(o_raddr);
  o_we_h  <= obj_we and obj_be(1);
  o_we_l  <= obj_we and obj_be(0);

  oram_proc : process (clk)
  begin
    if rising_edge(clk) then
      -- the CPU copy: writes and reads
      if o_we_h = '1' then oram_ch(oram_ca) <= obj_din(15 downto 8); end if;
      if o_we_l = '1' then oram_cl(oram_ca) <= obj_din( 7 downto 0); end if;
      obj_dout <= oram_ch(oram_ca) & oram_cl(oram_ca);
      -- The snapshot read port. It is a second read at a different address,
      -- so synthesis duplicates the c copy's RAM (about 1KB more).
      cp_h <= oram_ch(to_integer(cp_ra(9 downto 0)));
      cp_l <= oram_cl(to_integer(cp_ra(9 downto 0)));
      -- the drawing copy, written only during the snapshot
      if cp_we = '1' then
        oram_oh(cp_wa) <= cp_h;
        oram_ol(cp_wa) <= cp_l;
      end if;
      o_rdata  <= oram_oh(oram_ra) & oram_ol(oram_ra);
    end if;
  end process;

  -- The read address comes straight from pix_x; the output settles one clock
  -- later.
  sb_ra <= to_integer(not wr_bank & unsigned(pix_x));

  -- Clear when the write port is free, something is left to clear, and doing
  -- so would not run ahead of the scan. During horizontal blanking nothing is
  -- being displayed, so the rest can be cleared at will.
  clr_go <= '1' when sb_we = '0' and clr_a < 512
                     and (hb = '1' or clr_a < unsigned(pix_x)) else '0';

  sbuf_ram : process (clk)
  begin
    if rising_edge(clk) then
      -- One write port: drawing wins, clearing uses what is left
      if sb_we = '1' then
        sbuf(sb_wa) <= sb_wd;
      elsif clr_go = '1' then
        sbuf(to_integer((not wr_bank) & clr_a(8 downto 0))) <= (others => '0');
      end if;
      sb_q <= sbuf(sb_ra);
    end if;
  end process;

  s_color <= sb_q(7 downto 4);
  s_pen   <= sb_q(3 downto 0);

  main : process (clk)
    variable pen : std_logic_vector(3 downto 0);
    variable bx  : integer;
    variable c   : integer;
    variable cxx, cyy : integer range 0 to 7;
    variable zw_next : integer range 0 to 8191;
    variable tyy : integer range 0 to 15;
    variable ln  : integer;
  begin
    if rising_edge(clk) then
      sb_we <= '0';
      -- flag it if the next line starts before drawing finished
      ovf_i <= '0';
      -- advance the clear by one
      if clr_go = '1' then clr_a <= clr_a + 1; end if;
      if line_start = '1' and state /= ST_IDLE then ovf_i <= '1'; end if;
      -- Remember a vblank strobe that arrives mid-draw. Dropping it leaves
      -- the sprite ordering one frame stale.
      if frame_start = '1' and state /= ST_IDLE then fs_pend <= '1'; end if;
      if reset = '1' then
        state   <= ST_IDLE;
        w_req   <= '0';
        wr_bank <= '0';
        div_run <= '0';

      else
        -- The divider runs only while it is in use; div_run falls when done
        if div_run = '1' then
          if (div_r(30 downto 0) & div_n(div_i)) >= div_d then
            div_r <= (div_r(30 downto 0) & div_n(div_i)) - div_d;
            div_q(div_i) <= '1';
          else
            div_r <= div_r(30 downto 0) & div_n(div_i);
            div_q(div_i) <= '0';
          end if;
          if div_i = 0 then
            div_run <= '0';
          else
            div_i <= div_i - 1;
          end if;
        end if;

        case state is

          when ST_IDLE =>
            if frame_start = '1' or fs_pend = '1' then
              -- Snapshot the whole object RAM first: 1024 words in 1026
              -- clocks. Vertical blanking is 34 lines = 134,640 clocks, so
              -- there is plenty of room.
              fs_pend <= '0';
              cp_ra   <= (others => '0');
              cp_we   <= '0';
              state   <= ST_COPY;
            elsif line_start = '1' then
              wr_bank <= not wr_bank;
              clr_a   <= (others => '0');
              pri     <= 127;
              state   <= ST_NEXT_PRI;
            end if;

          -- Start of vblank: snapshot the object RAM before the CPU rewrites it
          when ST_COPY =>
            -- Both the read and the write take effect one clock later. The
            -- read of cp_ra was issued now, so cp_h/cp_l hold it on the next
            -- clock; queueing the same address as the write target copies it
            -- correctly on the clock after that.
            cp_wa <= to_integer(cp_ra(9 downto 0));
            cp_we <= '1';
            if cp_ra = 1023 then
              state <= ST_COPY_END;
            else
              cp_ra <= cp_ra + 1;
            end if;

          when ST_COPY_END =>
            -- wait for the last word to land before sorting
            cp_we <= '0';
            idx   <= 0;
            state <= ST_CLR_ORD;

          -- Frame start: rebuild the priority slot table; on a tie, later wins
          when ST_CLR_ORD =>
            ord(idx) <= (others => '0');
            if idx = 127 then
              idx   <= 0;
              state <= ST_SCAN0;
            else
              idx <= idx + 1;
            end if;

          when ST_SCAN0 =>
            o_raddr <= to_unsigned(idx * 8, 10);
            state   <= ST_SCAN1;

          when ST_SCAN1 =>
            o_raddr <= to_unsigned(idx * 8 + 1, 10);
            state   <= ST_SCAN1B;

          when ST_SCAN1B =>
            hiw   <= o_rdata;
            state <= ST_SCAN2;

          when ST_SCAN2 =>
            -- low word bit 15 = visible, high word bit 15 = suppress,
            -- low 7 bits = priority
            if o_rdata(15) = '1' and hiw(15) = '0' then
              ord(to_integer(unsigned(o_rdata(6 downto 0))))
                <= '1' & std_logic_vector(to_unsigned(idx, 7));
            end if;
            if idx = 127 then
              state <= ST_IDLE;
            else
              idx   <= idx + 1;
              state <= ST_SCAN0;
            end if;

          -- Start of a line: draw in priority order
          when ST_NEXT_PRI =>
            if ord(pri)(7) = '1' then
              spr     <= unsigned(ord(pri)(6 downto 0));
              o_raddr <= unsigned(ord(pri)(6 downto 0)) & "000";
              state   <= ST_RD0;
            elsif pri = 0 then
              state <= ST_IDLE;
            else
              pri <= pri - 1;
            end if;

          when ST_RD0 =>
            o_raddr <= spr & "001";
            state   <= ST_RD1;

          when ST_RD1 =>
            code    <= o_rdata;
            o_raddr <= spr & "010";
            state   <= ST_RD2;

          when ST_RD2 =>
            flags   <= o_rdata;
            o_raddr <= spr & "011";
            state   <= ST_RD3;

          when ST_RD3 =>
            oyr     <= resize(signed(o_rdata), 17);
            o_raddr <= spr & "100";
            state   <= ST_RD4;

          when ST_RD4 =>
            oxr     <= resize(signed(o_rdata), 17);
            o_raddr <= spr & "101";
            state   <= ST_RD5;

          when ST_RD5 =>
            xs      <= unsigned(o_rdata);
            o_raddr <= spr & "110";
            state   <= ST_SCALE_X;

          -- Scale. 0x40 means 1:1, and that case skips the division.
          when ST_SCALE_X =>
            ys    <= unsigned(o_rdata);
            flipx <= flags(10);
            flipy <= flags(11);
            slog  <= to_integer(unsigned(flags(9 downto 8)));
            if    flags(9 downto 8) = "00" then ssize <= 1;
            elsif flags(9 downto 8) = "01" then ssize <= 2;
            elsif flags(9 downto 8) = "10" then ssize <= 4;
            else                                ssize <= 8;
            end if;
            if code(15) = '1' or xs = 0 then
              state <= ST_NEXT_SPR;
            elsif xs = x"0040" then
              xsc   <= x"010000";
              state <= ST_SCALE_Y;
            else
              div_n   <= x"00400000";
              div_d   <= resize(xs, 32);
              div_q   <= (others => '0');
              div_r   <= (others => '0');
              div_i   <= 31;
              div_run <= '1';
              state   <= ST_XDONE;
            end if;

          when ST_XDONE =>
            if div_run = '0' then
              xsc   <= div_q(23 downto 0);
              state <= ST_SCALE_Y;
            end if;

          when ST_SCALE_Y =>
            color <= o_rdata(3 downto 0);
            if ys = 0 then
              state <= ST_NEXT_SPR;
            elsif ys = x"0040" then
              ysc   <= x"010000";
              state <= ST_ORIGIN;
            else
              div_n   <= x"00400000";
              div_d   <= resize(ys, 32);
              div_q   <= (others => '0');
              div_r   <= (others => '0');
              div_i   <= 31;
              div_run <= '1';
              state   <= ST_YDONE;
            end if;

          when ST_YDONE =>
            if div_run = '0' then
              ysc   <= div_q(23 downto 0);
              state <= ST_ORIGIN;
            end if;

          when ST_ORIGIN =>
            -- Centre it: move back up and left by (size x scale) >> 13
            oxr   <= oxr - resize(signed('0' & shift_right(to_unsigned(ssize, 5) * xsc, 13)), 17);
            oyr   <= oyr - resize(signed('0' & shift_right(to_unsigned(ssize, 5) * ysc, 13)), 17);
            cy    <= 0;
            state <= ST_RANGE;

          -- Skip a sprite that misses this scanline or lies wholly off the
          -- screen sideways with one test, instead of walking its cell rows.
          -- Its cells run contiguously from the origin to (size x scale + 2048)
          -- >> 12, so this covers exactly the rows and columns they would draw.
          -- The 2nd MIX Event Mode song select parks 70 128x128 sprites below
          -- and right of the screen (MAME 0.289); walking their cell rows took
          -- about 2000 of the 3960 clocks of every scanline.
          when ST_RANGE =>
            ln := to_integer(unsigned(line_no));
            -- ssize is a power of two, so a shift stands in for the multiply
            if ln < to_integer(oyr) or
               ln >= to_integer(oyr) + to_integer(shift_right(shift_left(resize(ysc, 27), slog) + 2048, 12)) or
               to_integer(oxr) >= 512 or
               to_integer(oxr) + to_integer(shift_right(shift_left(resize(xsc, 27), slog) + 2048, 12)) <= 0 then
              state <= ST_NEXT_SPR;
            else
              state <= ST_CY_TEST;
            end if;

          -- find which cell row this scanline falls in
          when ST_CY_TEST =>
            if ysc = x"010000" then
              sy <= oyr + to_signed(cy * 16, 17);
              zh <= 16;
            else
              sy <= oyr + resize(signed('0' & shift_right(to_unsigned(cy, 5) * ysc + 2048, 12)), 17);
              zh <= to_integer(shift_right(to_unsigned(cy + 1, 5) * ysc + 2048, 12)) -
                    to_integer(shift_right(to_unsigned(cy, 5) * ysc + 2048, 12));
            end if;
            state <= ST_TY;

          when ST_TY =>
            ln := to_integer(unsigned(line_no));
            if zh > 0 and ln >= to_integer(sy) and ln < to_integer(sy) + zh then
              if zh = 16 then
                ty    <= ln - to_integer(sy);
                cx    <= 0;
                state <= ST_CX_CALC;
              else
                div_n   <= to_unsigned((ln - to_integer(sy)) * 16, 32);
                div_d   <= to_unsigned(zh, 32);
                div_q   <= (others => '0');
                div_r   <= (others => '0');
                div_i   <= 31;
                div_run <= '1';
                state   <= ST_TYDONE;
              end if;
            elsif cy = ssize - 1 then
              state <= ST_NEXT_SPR;
            else
              cy    <= cy + 1;
              state <= ST_CY_TEST;
            end if;

          when ST_TYDONE =>
            if div_run = '0' then
              if div_q > 15 then ty <= 15; else ty <= to_integer(div_q(3 downto 0)); end if;
              cx    <= 0;
              state <= ST_CX_CALC;
            end if;

          when ST_CX_CALC =>
            if xsc = x"010000" then
              sx <= oxr + to_signed(cx * 16, 17);
              zw_next := 16;
            else
              sx <= oxr + resize(signed('0' & shift_right(to_unsigned(cx, 5) * xsc + 2048, 12)), 17);
              zw_next := to_integer(shift_right(to_unsigned(cx + 1, 5) * xsc + 2048, 12)) -
                    to_integer(shift_right(to_unsigned(cx, 5) * xsc + 2048, 12));
            end if;
            zw <= zw_next;
            -- Under heavy shrinking a cell can cover no pixels at all. Skip
            -- the ROM read and move to the next cell; without that, ST_PIX's
            -- exit condition px = zw-1 never holds and it hangs.
            if zw_next = 0 then
              state <= ST_NEXT_CX;
            else
              state <= ST_CELL;
            end if;

          when ST_CELL =>
            if flipx = '1' then cxx := ssize - 1 - cx; else cxx := cx; end if;
            if flipy = '1' then cyy := ssize - 1 - cy; else cyy := cy; end if;
            if flipy = '1' then tyy := 15 - ty;        else tyy := ty;  end if;
            c := to_integer(unsigned(code)) + XOFF(cxx) + YOFF(cyy);
            -- 128 bytes per tile = 32 words of 32 bits; a row is two words,
            -- 8 words apart
            w_addr <= to_unsigned((c * 32 + (tyy mod 8) + 16 * (tyy / 8)) mod 1048576, 20);
            w_req  <= '1';
            state  <= ST_ROMA_W;

          when ST_ROMA_W =>
            if rom_ack = '1' then
              romA   <= rom_data;
              w_addr <= w_addr + 8;
              state  <= ST_ROMB_W;
            end if;

          when ST_ROMB_W =>
            if rom_ack = '1' then
              romB  <= rom_data;
              w_req <= '0';
              px    <= 0;
              tx    <= 0;
              acc   <= 0;
              state <= ST_PIX;
            end if;

          when ST_PIX =>
            if flipx = '1' then
              pen := sprpen(romA, romB, 15 - tx);
            else
              pen := sprpen(romA, romB, tx);
            end if;
            bx := to_integer(sx) + px;
            if pen /= "0000" and bx >= 0 and bx < 512 then
              sb_wa <= to_integer(wr_bank & to_unsigned(bx, 9));
              sb_wd <= color & pen;
              sb_we <= '1';
            end if;
            if px = zw - 1 then
              state <= ST_NEXT_CX;
            else
              px <= px + 1;
              -- Next source pixel = floor((px+1)*16 / zw): one step when
              -- magnifying, several when shrinking
              if acc + 16 >= zw then
                acc <= acc + 16 - zw;
                if tx < 15 then tx <= tx + 1; end if;
                if acc + 16 - zw >= zw then
                  state <= ST_PIX_ADJ;
                end if;
              else
                acc <= acc + 16;
              end if;
            end if;

          when ST_PIX_ADJ =>
            if acc >= zw then
              acc <= acc - zw;
              if tx < 15 then tx <= tx + 1; end if;
            else
              state <= ST_PIX;
            end if;

          when ST_NEXT_CX =>
            if cx < ssize - 1 then
              cx    <= cx + 1;
              state <= ST_CX_CALC;
            else
              state <= ST_NEXT_SPR;
            end if;

          when ST_NEXT_SPR =>
            w_req <= '0';
            if pri = 0 then
              state <= ST_IDLE;
            else
              pri   <= pri - 1;
              state <= ST_NEXT_PRI;
            end if;

        end case;
      end if;
    end if;
  end process;

end architecture;
