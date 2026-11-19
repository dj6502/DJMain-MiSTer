-- ---------------------------------------------------------------------------
-- SDRAM arbiter
--
-- Connects five users to the single SDRAM. Measured demand:
--   tiles    2.90M accesses/s (32-bit reads)
--   sprites  1.55M accesses/s (32-bit reads)
--   sound    up to 2.83M accesses/s for both chips together (8-bit reads)
--   CPU      0.28M accesses/s (16-bit, after the instruction cache)
-- Each access takes 7-8 clocks at 96MHz (see sdram.vhd).
--
-- Priority is fixed: tiles > sprites > sound > CPU fetch > CPU data. To keep
-- the CPU from starving, it is promoted to the front after it has been passed
-- over a set number of times. Video goes ahead of the CPU because a scanline is
-- a hard deadline, while a stalled CPU only runs slower.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.sdram_pkg.all;

entity sdram_arb is
  generic (
    STARVE : integer := 64      -- promote the CPU after this many passes
  );
  port (
    clk    : in  std_logic;
    reset  : in  std_logic;

    -- user side
    p_addr : in  addr_arr;                                   -- byte address
    p_req  : in  std_logic_vector(NPORT-1 downto 0);
    p_we   : in  std_logic_vector(NPORT-1 downto 0);
    p_long : in  std_logic_vector(NPORT-1 downto 0);         -- 1 = 32-bit
    p_be   : in  std_logic_vector(2*NPORT-1 downto 0) := (others => '1');  -- byte enables for writes
    p_din  : in  d16_arr;
    p_dout : out d32_arr;
    p_ack  : out std_logic_vector(NPORT-1 downto 0);

    -- SDRAM controller side
    m_addr : out std_logic_vector(24 downto 0);
    m_req  : out std_logic;
    m_we   : out std_logic;
    m_long : out std_logic;
    m_be   : out std_logic_vector(1 downto 0);
    m_din  : out std_logic_vector(15 downto 0);
    m_dout : in  std_logic_vector(31 downto 0);
    m_ack  : in  std_logic;

    -- observation only
    busy_cnt : out std_logic_vector(31 downto 0);
    -- How many turns each port was given, and how often the CPU was promoted
    -- past the video ports for having waited too long. Measure these before
    -- changing the priority order.
    dbg_turns : out d32_arr;
    dbg_promo : out std_logic_vector(31 downto 0);
    max_wait : out std_logic_vector(15 downto 0)
  );
end entity;

architecture rtl of sdram_arb is
  signal cur    : integer range 0 to NPORT-1 := 0;
  signal active : std_logic := '0';
  signal wait_c : integer range 0 to 65535 := 0;
  signal starv  : integer range 0 to 65535 := 0;
  -- For one clock after acknowledging, do not pick that user again. A user
  -- drops req on the clock after it sees the ack, so picking it straight away
  -- would run the same request twice and hand stale data to the next one.
  signal last_p : integer range 0 to NPORT-1 := 0;
  signal last_v : std_logic := '0';
  signal nbusy  : unsigned(31 downto 0) := (others => '0');
  type cnt_arr is array (0 to NPORT-1) of unsigned(31 downto 0);
  signal turns : cnt_arr := (others => (others => '0'));
  signal promo : unsigned(31 downto 0) := (others => '0');
  signal mwait  : unsigned(15 downto 0) := (others => '0');
begin

  busy_cnt <= std_logic_vector(nbusy);
  turns_out : for i in 0 to NPORT-1 generate
    dbg_turns(i) <= std_logic_vector(turns(i));
  end generate;
  dbg_promo <= std_logic_vector(promo);
  max_wait <= std_logic_vector(mwait);

  process (clk)
    variable sel  : integer range 0 to NPORT;
  begin
    if rising_edge(clk) then
      if reset = '1' then
        active <= '0';
        m_req  <= '0';
        p_ack  <= (others => '0');
        nbusy  <= (others => '0');
        mwait  <= (others => '0');
        starv  <= 0;
        last_v <= '0';
        turns  <= (others => (others => '0'));
        promo  <= (others => '0');

      else
        p_ack  <= (others => '0');
        last_v <= '0';

        if active = '0' then
          -- pick who goes next
          sel := NPORT;
          if starv >= STARVE and p_req(P_CPU_I) = '1'
             and not (last_v = '1' and last_p = P_CPU_I) then
            sel := P_CPU_I;                 -- CPU promoted
          elsif starv >= STARVE and p_req(P_CPU_D) = '1'
                and not (last_v = '1' and last_p = P_CPU_D) then
            sel := P_CPU_D;
          else
            for i in 0 to NPORT-1 loop
              if sel = NPORT and p_req(i) = '1'
                 and not (last_v = '1' and last_p = i) then
                sel := i;
              end if;
            end loop;
          end if;

          if sel < NPORT then
            cur    <= sel;
            m_addr <= p_addr(sel);
            m_we   <= p_we(sel);
            m_long <= p_long(sel);
            m_din  <= p_din(sel);
            m_be   <= p_be(2*sel+1 downto 2*sel);
            m_req  <= '1';
            active <= '1';
            wait_c <= 0;
            if sel = P_CPU_I or sel = P_CPU_D then starv <= 0; end if;
            turns(sel) <= turns(sel) + 1;
            -- A turn the CPU only got because it had been passed over
            -- STARVE times; those are the ones taken from the video ports.
            if starv >= STARVE and (sel = P_CPU_I or sel = P_CPU_D) then
              promo <= promo + 1;
            end if;
          end if;

          -- count how often the CPU asked and was passed over
          if (p_req(P_CPU_I) = '1' or p_req(P_CPU_D) = '1')
             and sel /= P_CPU_I and sel /= P_CPU_D and starv < 65535 then
            starv <= starv + 1;
          end if;

        else
          nbusy  <= nbusy + 1;
          wait_c <= wait_c + 1;
          if m_ack = '1' then
            m_req       <= '0';
            active      <= '0';
            p_dout(cur) <= m_dout;
            p_ack(cur)  <= '1';
            last_p      <= cur;
            last_v      <= '1';
            if to_unsigned(wait_c, 16) > mwait then
              mwait <= to_unsigned(wait_c, 16);
            end if;
          end if;
        end if;
      end if;
    end if;
  end process;

end architecture;
