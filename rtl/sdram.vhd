-- ---------------------------------------------------------------------------
-- SDRAM controller
--
-- A VHDL port of MiSTer's sdram.sv (Copyright (c) 2018 Sorgelig, GPLv3) with
-- two changes for this core.
--
--   1. One port instead of several. Priority is already resolved by our own
--      sdram_arb, so this only has to serve one request at a time.
--   2. A 32-bit read (m_long) was added. Tiles and sprites read 32 bits at a
--      time, and splitting that into two 16-bit accesses does not leave enough
--      bandwidth; a burst of length 2 costs only one extra clock.
--
-- The second change also required a different address mapping. The original
-- put the low bits in the row and the high bits in the column, so neighbouring
-- words land in different rows, which bursting cannot use. This uses the
-- straightforward mapping instead: row high, column low. Every access
-- auto-precharges, so the change costs nothing in clocks per access.
--
--   word address(23:0) = m_addr(24:1)
--     column  wa( 8:0)   9 bits
--     bank    wa(10:9)   2 bits
--     row     wa(23:11) 13 bits
--
-- Clocks per access (at 96MHz)
--   16-bit read or write ... 7 clocks (73ns)
--   32-bit read          ... 8 clocks (83ns)
--   refresh              ... 7 clocks
-- With auto-precharge on every access, an already-open row makes no difference.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity sdram is
  generic (
    -- tRCD: the wait from ACTIVE to READ/WRITE
    RASCAS_DELAY : integer := 2;
    -- CAS latency; 2 is enough below 100MHz.
    -- Warning: this only sets the initial read timing (st_rd0/st_rd1). The
    -- mode register is always loaded from mode_of(cl3), and the read timing
    -- is reloaded from cl3 whenever cl3 changes. Setting this to 3 alone
    -- leaves the chip at CAS 2 while reads sample a clock late, which breaks
    -- reads; select the latency with the cl3 port.
    CAS_LATENCY  : integer := 2;
    -- Refresh interval in clocks: 8192 rows every 64ms is 7.81us, which is 750
    -- clocks at 96MHz. 700 leaves some margin.
    RFS_CNT      : integer := 700;
    -- Clocks to sit still after power-up. The datasheet asks for 100us or more,
    -- which is 9600 clocks at 96MHz.
    INIT_WAIT    : integer := 9600
  );
  port (
    clk   : in  std_logic;
    -- while high, redo the initialisation
    init  : in  std_logic;
    -- 1 selects CAS latency 3, to check timing margin on real hardware
    cl3   : in  std_logic := '0';

    -- Arbiter side; m_ack is high for exactly one clock
    m_addr : in  std_logic_vector(24 downto 0);   -- byte address
    m_req  : in  std_logic;
    m_we   : in  std_logic;
    m_long : in  std_logic;                       -- 1 = 32-bit read
    m_be   : in  std_logic_vector(1 downto 0);    -- byte enables for writes
    m_din  : in  std_logic_vector(15 downto 0);
    m_dout : out std_logic_vector(31 downto 0);   -- high = addressed word, low = the next one
    m_ack  : out std_logic;
    -- high once initialisation is done
    ready  : out std_logic;

    -- For comparing against real hardware: the request actually accepted, so
    -- that "address asked for" and "address read" can be checked against each
    -- other.
    dbg_la : out std_logic_vector(24 downto 0) := (others => '0');
    dbg_lw : out std_logic := '0';
    dbg_ll : out std_logic := '0';
    -- The raw values on the bus around the last read (four clocks), and
    -- whether we were driving it at the time: a window onto what the pins
    -- really did.
    dbg_dq : out std_logic_vector(63 downto 0) := (others => '0');
    dbg_oe : out std_logic := '0';
    -- Refreshes issued, to confirm the DRAM is actually being kept alive
    dbg_ref : out std_logic_vector(31 downto 0) := (others => '0');

    -- SDRAM pins. SDRAM_CLK is a DDR output, so it is generated one level up.
    SDRAM_DQ   : inout std_logic_vector(15 downto 0);
    SDRAM_A    : out   std_logic_vector(12 downto 0);
    SDRAM_DQML : out   std_logic;
    SDRAM_DQMH : out   std_logic;
    SDRAM_BA   : out   std_logic_vector(1 downto 0);
    SDRAM_nCS  : out   std_logic;
    SDRAM_nWE  : out   std_logic;
    SDRAM_nRAS : out   std_logic;
    SDRAM_nCAS : out   std_logic;
    SDRAM_CKE  : out   std_logic
  );
end entity;

architecture rtl of sdram is

  -- Mode register contents: burst length 2, sequential, single-location
  -- writes. Only the CAS latency is selectable (2 or 3) from outside, to see
  -- how much timing margin real hardware has. This and the st_rd0/st_rd1
  -- update at the mode rewrite are where the CAS latency is really selected;
  -- the CAS_LATENCY generic does not reach either.
  function mode_of(cl3 : std_logic) return std_logic_vector is
  begin
    if cl3 = '1' then
      return "000" & '1' & "00" & "011" & '0' & "001";
    else
      return "000" & '1' & "00" & "010" & '0' & "001";
    end if;
  end function;

  -- commands (nRAS, nCAS, nWE)
  subtype cmd_t is std_logic_vector(2 downto 0);
  constant CMD_NOP          : cmd_t := "111";
  constant CMD_ACTIVE       : cmd_t := "011";
  constant CMD_READ         : cmd_t := "101";
  constant CMD_WRITE        : cmd_t := "100";
  constant CMD_PRECHARGE    : cmd_t := "010";
  constant CMD_AUTO_REFRESH : cmd_t := "001";
  constant CMD_LOAD_MODE    : cmd_t := "000";

  -- State numbering. A pin changes one clock after the assignment, and that
  -- clock is counted here:
  --   ACTIVE is written at st=ST_START -> the chip sees it at st=ST_START+1
  --   READ is written at st=ST_CONT    -> the chip sees it at st=ST_CONT+1
  --   data appears CAS_LATENCY later   -> it is on the bus during st=st_rd0
  constant ST_START : integer := 1;
  constant ST_CONT  : integer := ST_START + RASCAS_DELAY;         -- 3
  -- 6 with CAS 2, 7 with CAS 3. Selectable, so these are signals, not constants.
  signal st_rd0 : integer range 0 to 10 := ST_CONT + CAS_LATENCY + 1;
  signal st_rd1 : integer range 0 to 10 := ST_CONT + CAS_LATENCY + 2;

  signal st      : integer range 0 to 10 := 0;
  signal st_last : integer range 0 to 10 := ST_CONT + CAS_LATENCY + 2;
  -- raised when the mode register needs rewriting
  signal mode_req : std_logic := '0';
  signal cl3_d    : std_logic := '0';
  signal is_mode  : std_logic := '0';

  -- Start-up sequence; icnt counts down through the fixed steps
  signal icnt   : integer range 0 to 31 := 31;
  signal iwait  : integer range 0 to INIT_WAIT := INIT_WAIT;
  signal normal : std_logic := '0';

  signal busy   : std_logic := '0';
  signal is_ref : std_logic := '0';
  signal is_we  : std_logic := '0';
  signal cool   : std_logic := '0';
  signal rfs_t  : integer range 0 to 1023 := 0;

  signal a_col : std_logic_vector(8 downto 0)  := (others => '0');
  signal dqm   : std_logic_vector(1 downto 0)  := "00";
  signal wdata : std_logic_vector(15 downto 0) := (others => '0');

  signal cmd    : cmd_t := CMD_NOP;
  signal a_out  : std_logic_vector(12 downto 0) := (others => '0');
  signal ba_out : std_logic_vector(1 downto 0)  := "00";
  signal dqm_h  : std_logic := '0';
  signal dqm_l  : std_logic := '0';
  signal dq_out : std_logic_vector(15 downto 0) := (others => '0');
  -- One output enable per pin. A single enable driving all 16 pins cannot sit
  -- in the I/O cell registers and ends up on a long wire from the fabric.
  signal dq_oe  : std_logic_vector(15 downto 0) := (others => '0');
  -- A capture register of its own, copying the bus unconditionally every
  -- clock. Making it conditional, or writing it from two places, keeps it out
  -- of the I/O cell.
  signal dq_in  : std_logic_vector(15 downto 0) := (others => '0');
  signal dq_hist : std_logic_vector(63 downto 0) := (others => '0');
  signal oe_seen : std_logic := '0';
  signal ref_cnt : unsigned(31 downto 0) := (others => '0');

  -- All 16 output enables always carry the same value, so left alone Quartus
  -- merges them into one. Merged, a single register drives 16 pins, cannot sit
  -- in the I/O cells, and the extra routing costs timing. Say so explicitly.
  attribute preserve   : boolean;
  attribute dont_merge : boolean;
  attribute preserve   of dq_oe : signal is true;
  attribute dont_merge of dq_oe : signal is true;
  attribute preserve   of dq_in : signal is true;
begin

  -- The address goes out one clock ahead of the command, so ACTIVE to READ
  -- must be at least 2.
  assert RASCAS_DELAY >= 2
    report "RASCAS_DELAY must be >= 2" severity failure;

  SDRAM_nCS  <= '0';
  SDRAM_CKE  <= '1';
  SDRAM_nRAS <= cmd(2);
  SDRAM_nCAS <= cmd(1);
  SDRAM_nWE  <= cmd(0);
  SDRAM_A    <= a_out;
  SDRAM_BA   <= ba_out;
  -- The byte masks carry the same value as part of the column address, but
  -- get registers of their own: one register driving three pins cannot sit in
  -- the I/O cell registers, and the long wire from the fabric arrives late.
  SDRAM_DQMH <= dqm_h;
  SDRAM_DQML <= dqm_l;
  dq_gen : for i in 0 to 15 generate
    SDRAM_DQ(i) <= dq_out(i) when dq_oe(i) = '1' else 'Z';
  end generate;
  ready      <= normal;
  dbg_ref    <= std_logic_vector(ref_cnt);

  -- Sample the bus every clock. The dedicated stage lets this live in the I/O
  -- cell input registers, so the wire delay is the same on every pin.
  dq_capture : process (clk)
  begin
    if rising_edge(clk) then
      dq_in   <= SDRAM_DQ;
      dq_hist <= dq_hist(47 downto 0) & dq_in;
    end if;
  end process;

  process (clk)
    variable wa : unsigned(23 downto 0);
  begin
    if rising_edge(clk) then
      m_ack <= '0';
      dq_oe <= (others => '0');
      cmd   <= CMD_NOP;

      if init = '1' then
        st     <= 0;
        busy   <= '0';
        cool   <= '0';
        is_ref <= '0';
        icnt   <= 31;
        iwait  <= INIT_WAIT;
        normal <= '0';
        rfs_t  <= 0;

      elsif normal = '0' then
        -- -----------------------------------------------------------
        -- Start-up sequence
        --   1. do nothing for at least 100us
        --   2. precharge all banks
        --   3. 15 auto-refreshes
        --   4. load the mode register
        -- -----------------------------------------------------------
        if iwait /= 0 then
          iwait <= iwait - 1;

        elsif st = 0 then
          if icnt = 0 then
            normal <= '1';
          else
            st <= ST_START;
          end if;

        elsif st = st_rd0 then
          st   <= 0;
          icnt <= icnt - 1;

        else
          st <= st + 1;
        end if;

        -- Drive the address one clock ahead of the command. The SDRAM ignores
        -- the address during NOP, so it is harmless and gives the wires two
        -- clocks to settle.
        if iwait = 0 and st = 0 and icnt /= 0 then
          ba_out <= "00";
          dqm_h  <= '0'; dqm_l <= '0';
          if icnt = 20 then
            a_out <= "0010000000000";      -- A10=1 means all banks
          elsif icnt = 2 then
            a_out <= mode_of(cl3);
          else
            a_out <= (others => '0');
          end if;
        end if;

        if iwait = 0 and st = ST_START then
          if icnt = 20 then
            cmd <= CMD_PRECHARGE;
          elsif icnt <= 18 and icnt >= 4 then
            cmd <= CMD_AUTO_REFRESH;
          elsif icnt = 2 then
            cmd <= CMD_LOAD_MODE;
          else
            cmd <= CMD_NOP;
          end if;
        end if;

      else
        -- -----------------------------------------------------------
        -- normal operation
        -- -----------------------------------------------------------
        if rfs_t /= 0 then rfs_t <= rfs_t - 1; end if;

        -- queue a rewrite when the selection changes
        cl3_d <= cl3;
        if cl3 /= cl3_d then mode_req <= '1'; end if;

        if busy = '0' then
          cool <= '0';
          if mode_req = '1' then
            -- Rewrite the mode register. Auto-precharge has left every bank
            -- closed, so it can be issued straight away.
            mode_req <= '0';
            is_mode  <= '1';
            is_ref   <= '0';
            busy     <= '1';
            st       <= ST_START;
            st_last  <= ST_START;
            a_out    <= mode_of(cl3);        -- address goes out one clock early
            ba_out   <= "00";
            dqm_h    <= '0'; dqm_l <= '0';
            if cl3 = '1' then
              st_rd0 <= ST_CONT + 4;   -- CAS 3
              st_rd1 <= ST_CONT + 5;
            else
              st_rd0 <= ST_CONT + 3;   -- CAS 2
              st_rd1 <= ST_CONT + 4;
            end if;
          elsif rfs_t = 0 then
            -- refresh takes priority over everything
            rfs_t   <= RFS_CNT;
            ref_cnt <= ref_cnt + 1;
            is_ref  <= '1';
            is_mode <= '0';
            busy    <= '1';
            st      <= ST_START;
            st_last <= st_rd0 + 1;
            a_out   <= (others => '0');      -- address goes out one clock early
            ba_out  <= "00";
            dqm_h   <= '0'; dqm_l <= '0';

          elsif m_req = '1' and cool = '0' then
            wa := unsigned(m_addr(24 downto 1));
            dbg_la <= m_addr;
            dbg_lw <= m_we;
            dbg_ll <= m_long;
            a_col <= std_logic_vector(wa(8 downto 0));
            -- the row address goes out one clock before ACTIVE
            a_out  <= std_logic_vector(wa(23 downto 11));
            ba_out <= std_logic_vector(wa(10 downto 9));
            wdata <= m_din;
            is_we <= m_we;
            if m_we = '1' then
              dqm <= not m_be;
            else
              dqm <= "00";
            end if;
            is_ref  <= '0';
            is_mode <= '0';
            busy    <= '1';
            st      <= ST_START;
            if m_long = '1' and m_we = '0' then
              st_last <= st_rd1 + 1;
            else
              st_last <= st_rd0 + 1;
            end if;
            -- A burst of length 2 wraps within the lowest column bit, so a
            -- 32-bit read address must be 4-byte aligned.
            assert not (m_long = '1' and m_we = '0' and m_addr(1) = '1')
              report "long read address is not 4-byte aligned"
              severity error;
          end if;

        else
          if st = ST_START then
            -- address, bank and DQM were driven on the previous clock
            if is_mode = '1' then
              cmd <= CMD_LOAD_MODE;
            elsif is_ref = '1' then
              cmd <= CMD_AUTO_REFRESH;
            else
              cmd <= CMD_ACTIVE;
            end if;

          elsif st = ST_CONT - 1 and is_ref = '0' and is_mode = '0' then
            -- A(12:11) = byte mask, A(10) = 1 selects auto-precharge.
            -- Driven one clock before READ/WRITE (assumes RASCAS_DELAY >= 2).
            a_out <= dqm & "10" & a_col;
            dqm_h <= dqm(1); dqm_l <= dqm(0);

          elsif st = ST_CONT and is_ref = '0' and is_mode = '0' then
            if is_we = '1' then
              cmd    <= CMD_WRITE;
              dq_out <= wdata;
              dq_oe  <= (others => '1');
            else
              cmd <= CMD_READ;
            end if;
          end if;

          -- Pick up the read data straight off the bus
          if is_ref = '0' and is_mode = '0' and is_we = '0' then
            if st = st_rd0 + 1 then m_dout(31 downto 16) <= dq_in; end if;
            if st = st_rd1 + 1 then
              m_dout(15 downto  0) <= dq_in;
              -- Keep the window around the capture. dq_hist lags by one
              -- clock, so slicing here leaves the four clocks around st_rd0.
              dbg_dq <= dq_hist(47 downto 0) & dq_in;
              dbg_oe <= oe_seen;
            end if;
          end if;
          if st = ST_START then oe_seen <= '0'; end if;
          if dq_oe /= x"0000" then oe_seen <= '1'; end if;

          if st = st_last then
            st   <= 0;
            busy <= '0';
            if is_ref = '0' and is_mode = '0' then
              m_ack <= '1';
              cool  <= '1';
            end if;
          else
            st <= st + 1;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
