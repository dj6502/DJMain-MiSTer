-- ---------------------------------------------------------------------------
-- Judgement window table
--
-- A chart starts with entries that set the six judgement boundaries for its
-- song. Some titles have songs whose GREAT window is much narrower than the
-- rest. The CPU can be made to read other boundaries for them; work RAM is
-- never written.
--
-- mode:
--   00  nothing is changed
--   01  the charts listed in the table read the table's boundaries
--   1x  every chart: each boundary entry in the first MASK_WORDS words is
--       widened to the table's boundary, with the GREAT boundaries moved out
--       by extra frames each side. A boundary that is already wider is kept.
--
-- The table arrives as big-endian 16-bit words on one ioctl index:
--
--   word 0        work RAM word index of the chart, a multiple of MASK_WORDS
--   words 1-3     the six boundaries, one byte each, in order
--   words 4...    three words per chart (none is fine):
--                   key high, key low,
--                   word offset of the first boundary's data word
--
-- The game copies each chart into work RAM with ascending 16-bit writes (as
-- measured on every title in MAME 0.289). A write to the chart's first word
-- starts a key over the first HASH_WORDS words; when the last one is written
-- the key is looked up, once per chart, so the table's length costs no logic
-- and the lookup is finished long before the game reads the boundaries.
--
-- A boundary entry is a zero time word followed by a data word whose high byte
-- is the boundary and whose low byte is its type: 0x06, 0x16 ... 0x56. Some
-- charts carry a second set; the last one found on the disks ends at word 53.
-- ---------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity judge_table is
  port (
    clk        : in  std_logic;
    reset      : in  std_logic;                        -- forgets the match only
    mode       : in  std_logic_vector(1 downto 0);
    extra      : in  std_logic_vector(1 downto 0);     -- frames, every-chart mode

    -- The table transfer
    clear      : in  std_logic;
    load_we    : in  std_logic;
    load_data  : in  std_logic_vector(15 downto 0);

    -- The work RAM write port
    snoop_we   : in  std_logic_vector(1 downto 0);
    snoop_addr : in  integer range 0 to 32767;
    snoop_data : in  std_logic_vector(15 downto 0);

    -- The word being read: addr is presented with the RAM's address, din is
    -- the RAM's registered output a clock later
    addr       : in  std_logic_vector(14 downto 0);
    din        : in  std_logic_vector(15 downto 0);
    dout       : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of judge_table is

  constant HASH_WORDS : integer := 32;
  constant MASK_WORDS : integer := 64;
  constant KEY_ROTATE : integer := 5;
  constant TBL_LOG    : integer := 10;
  constant TBL_SIZE   : integer := 2**TBL_LOG;
  constant HDR_WORDS  : integer := 4;
  constant BOUNDARIES : integer := 6;
  constant GREAT_EARLY: integer := 2;
  constant GREAT_LATE : integer := 3;
  constant TYPE_LOW   : std_logic_vector(3 downto 0) := x"6";

  subtype word_t is std_logic_vector(15 downto 0);
  type ram_t is array (0 to TBL_SIZE-1) of word_t;
  signal ram : ram_t;

  type repl_t is array (0 to BOUNDARIES-1) of std_logic_vector(7 downto 0);
  signal repl   : repl_t := (others => (others => '0'));
  signal wide   : repl_t;
  signal hdr_ok : std_logic := '0';                    -- base and boundaries loaded

  signal base     : unsigned(14 downto 0) := (others => '0');
  signal load_cnt : integer range 0 to HDR_WORDS + TBL_SIZE := 0;
  signal tbl_n    : integer range 0 to TBL_SIZE := 0;
  signal tbl_we   : std_logic := '0';
  signal tbl_wa   : integer range 0 to TBL_SIZE-1 := 0;
  signal tbl_wd   : word_t := (others => '0');
  signal tbl_q    : word_t := (others => '0');

  signal acc : unsigned(31 downto 0) := (others => '0');
  signal cnt : integer range 0 to MASK_WORDS-1 := 0;

  type state_t is (S_IDLE, S_WAIT, S_CMP);
  signal st      : state_t := S_IDLE;
  signal scan_a  : integer range 0 to TBL_SIZE-1 := 0;
  signal phase   : integer range 0 to 2 := 0;
  signal hi_ok   : std_logic := '0';
  signal key_ok  : std_logic := '0';

  signal active  : std_logic := '0';
  signal first_a : unsigned(14 downto 0) := (others => '0');

  -- The read about to happen: replace its high byte with val_q if its low
  -- byte is exp_q. Decided a clock early, so the RAM's output only meets one
  -- compare on its way to the CPU.
  signal sel_q   : std_logic := '0';
  signal val_q   : std_logic_vector(7 downto 0) := (others => '0');
  signal exp_q   : std_logic_vector(7 downto 0) := (others => '0');

  -- Every chart: the data words of the first MASK_WORDS as written, and which
  -- of them follow a zero time
  type slot_t is array (0 to MASK_WORDS/2-1) of std_logic_vector(7 downto 0);
  signal zval    : slot_t := (others => (others => '0'));
  signal ztyp    : slot_t := (others => (others => '0'));
  signal zmask   : std_logic_vector(MASK_WORDS/2-1 downto 0) := (others => '0');
  signal prev_z  : std_logic := '0';
  signal all_ok  : std_logic := '0';

begin

  wide_gen : for k in 0 to BOUNDARIES-1 generate
    wide(k) <= std_logic_vector(signed(repl(k)) - signed(resize(unsigned(extra), 8)))
                 when k = GREAT_EARLY else
               std_logic_vector(signed(repl(k)) + signed(resize(unsigned(extra), 8)))
                 when k = GREAT_LATE else
               repl(k);
  end generate;

  dout <= val_q & din(7 downto 0) when sel_q = '1' and din(7 downto 0) = exp_q
          else din;

  table_ram : process (clk)
  begin
    if rising_edge(clk) then
      if tbl_we = '1' then ram(tbl_wa) <= tbl_wd; end if;
      tbl_q <= ram(scan_a);
    end if;
  end process;

  process (clk)
    variable idx  : unsigned(14 downto 0);
    variable diff : unsigned(14 downto 0);
    variable word : integer range 0 to HDR_WORDS + TBL_SIZE;
    variable z    : std_logic;
    variable s    : integer range 0 to MASK_WORDS/2-1;
    variable t    : std_logic_vector(7 downto 0);
    variable k    : integer range 0 to 7;
  begin
    if rising_edge(clk) then
      tbl_we <= '0';

      -- Find the chart in the table
      case st is
        when S_IDLE => null;
        when S_WAIT => st <= S_CMP;
        when S_CMP =>
          if phase = 2 and key_ok = '1' then
            active  <= '1';
            first_a <= base + unsigned(tbl_q(7 downto 0));
            st      <= S_IDLE;
          elsif scan_a = tbl_n - 1 then
            st <= S_IDLE;
          else
            scan_a <= scan_a + 1;
            st     <= S_WAIT;
          end if;
          if phase = 0 then
            hi_ok <= '0';
            if unsigned(tbl_q) = acc(31 downto 16) then hi_ok <= '1'; end if;
            phase <= 1;
          elsif phase = 1 then
            key_ok <= '0';
            if hi_ok = '1' and unsigned(tbl_q) = acc(15 downto 0) then
              key_ok <= '1';
            end if;
            phase <= 2;
          else
            phase <= 0;
          end if;
      end case;

      -- Follow the chart being written
      z := '0';
      if snoop_data = x"0000" then z := '1'; end if;
      if hdr_ok = '1' and snoop_we /= "00" then
        idx := to_unsigned(snoop_addr, 15) - base;
        if idx < MASK_WORDS then
          -- Any write here other than the chart copy itself makes what was
          -- noted for the every-chart mode stale, so that mode stops for it
          if snoop_we /= "11" then
            cnt    <= 0;
            all_ok <= '0';
            if idx = 0 then active <= '0'; st <= S_IDLE; end if;
          elsif idx = 0 then
            acc    <= x"0000" & unsigned(snoop_data);
            cnt    <= 1;
            prev_z <= z;
            active <= '0';
            all_ok <= '0';
            st     <= S_IDLE;
          elsif cnt /= 0 and to_integer(idx) = cnt then
            if idx < HASH_WORDS then
              acc <= rotate_left(acc, KEY_ROTATE) xor (x"0000" & unsigned(snoop_data));
            end if;
            if idx(0) = '0' then
              prev_z <= z;
            else
              zmask(to_integer(idx(5 downto 1))) <= prev_z;
              zval(to_integer(idx(5 downto 1)))  <= snoop_data(15 downto 8);
              ztyp(to_integer(idx(5 downto 1)))  <= snoop_data(7 downto 0);
            end if;
            if cnt = HASH_WORDS-1 and tbl_n /= 0 then
              scan_a <= 0;
              phase  <= 0;
              key_ok <= '0';
              st     <= S_WAIT;
            end if;
            if cnt = MASK_WORDS-1 then
              cnt    <= 0;
              -- The read side matches the chart by the address bits above
              -- bit 5, so a base off a 64-word boundary would put the wrong
              -- words under the mask. Such a table leaves the mode off.
              if base(5 downto 0) = 0 then all_ok <= '1'; end if;
            else
              cnt <= cnt + 1;
            end if;
          else
            cnt    <= 0;
            all_ok <= '0';
          end if;
        end if;
      end if;

      -- The word about to be read
      sel_q <= '0';
      diff := unsigned(addr) - first_a;
      if mode = "01" then
        k := to_integer(diff(3 downto 1));
        if active = '1' and diff(14 downto 4) = 0 and diff(0) = '0'
           and k < BOUNDARIES then
          sel_q <= '1';
          val_q <= repl(k);
          exp_q <= '0' & std_logic_vector(diff(3 downto 1)) & TYPE_LOW;
        end if;
      elsif mode(1) = '1' then
        -- base is aligned, so no subtraction on this path
        s := to_integer(unsigned(addr(5 downto 1)));
        t := ztyp(s);
        k := to_integer(unsigned(t(6 downto 4)));
        if all_ok = '1' and unsigned(addr(14 downto 6)) = base(14 downto 6)
           and addr(0) = '1' and zmask(s) = '1'
           and t(7) = '0' and t(3 downto 0) = TYPE_LOW and k < BOUNDARIES then
          if (k <  BOUNDARIES/2 and signed(wide(k)) < signed(zval(s))) or
             (k >= BOUNDARIES/2 and signed(wide(k)) > signed(zval(s))) then
            sel_q <= '1';
            val_q <= wide(k);
            exp_q <= t;
          end if;
        end if;
      end if;

      if reset = '1' then
        active <= '0';
        all_ok <= '0';
        cnt    <= 0;
        st     <= S_IDLE;
      end if;

      -- The table itself
      if clear = '1' then
        load_cnt <= 0;
        tbl_n    <= 0;
        hdr_ok   <= '0';
        active   <= '0';
        all_ok   <= '0';
        cnt      <= 0;
        st       <= S_IDLE;
      elsif load_we = '1' then
        word := load_cnt;
        if word = 0 then
          base <= unsigned(load_data(14 downto 0));
        elsif word < HDR_WORDS then
          repl((word-1)*2)   <= load_data(15 downto 8);
          repl((word-1)*2+1) <= load_data( 7 downto 0);
          if word = HDR_WORDS-1 then hdr_ok <= '1'; end if;
        elsif word - HDR_WORDS < TBL_SIZE then
          tbl_wa <= word - HDR_WORDS;
          tbl_wd <= load_data;
          tbl_we <= '1';
          tbl_n  <= word - HDR_WORDS + 1;
        end if;
        if word < HDR_WORDS + TBL_SIZE then
          load_cnt <= word + 1;
        end if;
      end if;
    end if;
  end process;

end architecture;
