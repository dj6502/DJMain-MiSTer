-- ---------------------------------------------------------------------------
-- Instruction cache for the program ROM
--
-- TG68K has no instruction cache of its own, unlike a real 68020, so without
-- one it reads SDRAM on nearly every CPU cycle (measured: 999,899 reads per
-- 1,000,000 clocks). The arbiter then throttles it and the core never reaches
-- the speed of the real board.
--
-- 4KB, 16-byte lines, direct mapped. Hit rate on the real bus addresses traced
-- out of MAME: 98.8% at 1KB, 99.4% at 4KB, 99.7% at 8KB. 8KB buys only 0.3%,
-- so 4KB it is. For reference, MAME's measurement of real play shows the
-- 68020's own 256-byte cache bringing program ROM reads down to 275K/s.
--
-- The program ROM never changes, so there is no invalidation mechanism.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity icache is
  generic (
    ADDR_W   : integer := 24;   -- address width in bytes
    LINE_LOG : integer := 4;    -- line size is 2^LINE_LOG bytes
    IDX_LOG  : integer := 8     -- 2^IDX_LOG lines
  );
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- Set to 1 to bypass the cache and read SDRAM every time. This exists to
    -- tell on real hardware whether the cache is behind a problem.
    bypass : in  std_logic := '0';

    -- CPU side, 16-bit reads
    c_addr : in  std_logic_vector(ADDR_W-1 downto 0);
    c_req  : in  std_logic;
    c_dout : out std_logic_vector(15 downto 0);
    c_ack  : out std_logic;

    -- SDRAM side, 32-bit reads
    m_addr : out std_logic_vector(ADDR_W-1 downto 0);
    m_req  : out std_logic;
    m_ack  : in  std_logic;
    m_din  : in  std_logic_vector(31 downto 0);

    -- observation only
    n_hit  : out std_logic_vector(31 downto 0);
    n_miss : out std_logic_vector(31 downto 0)
  );
end entity;

architecture rtl of icache is
  constant NLINE : integer := 2 ** IDX_LOG;
  constant NWORD : integer := 2 ** (LINE_LOG - 1);          -- 16-bit words per line
  constant TAG_W : integer := ADDR_W - LINE_LOG - IDX_LOG;

  -- Store the data as 32-bit words. SDRAM returns 32 bits per access, so with
  -- 16-bit storage one clock would have to write two places at once. On-chip
  -- RAM has a single write port, so written that way it is not inferred as RAM
  -- at all and becomes a pile of flip-flops.
  constant NW32  : integer := 2 ** (LINE_LOG - 2);          -- 32-bit words per line
  type data_t is array (0 to NLINE * NW32 - 1) of std_logic_vector(31 downto 0);
  type tag_t  is array (0 to NLINE - 1) of std_logic_vector(TAG_W-1 downto 0);
  signal cdata : data_t;
  signal ctag  : tag_t;

  -- Keep reads and writes in dedicated processes so this is inferred as
  -- on-chip RAM. The read address comes straight from c_addr: drive it during
  -- ST_IDLE and the value is on cd_q by the following ST_LOOK.
  signal cd_ra : integer range 0 to NLINE * NW32 - 1 := 0;
  signal cd_wa : integer range 0 to NLINE * NW32 - 1 := 0;
  signal cd_we : std_logic := '0';
  signal cd_q  : std_logic_vector(31 downto 0) := (others => '0');
  -- The 32-bit word of the filled line that the CPU actually asked for. RAM
  -- cannot be read back on the clock it was written, so grab it on the way in.
  signal fill_w : std_logic_vector(31 downto 0) := (others => '0');
  signal cval  : std_logic_vector(NLINE-1 downto 0) := (others => '0');

  -- Register the tag and valid reads as well. Comparing straight through a
  -- 256-way selector did not make timing at 96MHz.
  signal ct_ra  : integer range 0 to NLINE-1 := 0;
  signal ctag_q : std_logic_vector(TAG_W-1 downto 0) := (others => '0');
  signal cval_q : std_logic := '0';

  type state_t is (ST_IDLE, ST_LOOK, ST_FILL_REQ, ST_FILL_WAIT, ST_FILL_GAP, ST_DONE);
  signal state : state_t := ST_IDLE;

  signal idx   : integer range 0 to NLINE-1 := 0;
  signal tag   : std_logic_vector(TAG_W-1 downto 0) := (others => '0');
  signal woff  : integer range 0 to NWORD-1 := 0;
  signal fill  : integer range 0 to NW32-1 := 0;

  signal hits, misses : unsigned(31 downto 0) := (others => '0');

  -- VHDL-93 cannot read an out port (Quartus rejects it), so keep an internal
  -- copy and drive the port from it.
  signal c_ack_i : std_logic := '0';

  function get_idx(a : std_logic_vector) return integer is
  begin
    return to_integer(unsigned(a(LINE_LOG + IDX_LOG - 1 downto LINE_LOG)));
  end function;
  function get_tag(a : std_logic_vector) return std_logic_vector is
  begin
    return a(ADDR_W-1 downto LINE_LOG + IDX_LOG);
  end function;
  function get_woff(a : std_logic_vector) return integer is
  begin
    return to_integer(unsigned(a(LINE_LOG-1 downto 1)));
  end function;
begin

  c_ack <= c_ack_i;

  -- -------------------------------------------------------------------
  -- Cache data: one write port, one read port
  -- -------------------------------------------------------------------
  cd_ra <= get_idx(c_addr) * NW32 + get_woff(c_addr) / 2;
  ct_ra <= get_idx(c_addr);

  -- Read during ST_IDLE and the value is there by the next ST_LOOK. Tags are
  -- written in ST_FILL_WAIT, at least two clocks before any ST_LOOK, so a
  -- just-written tag is never missed.
  tag_read : process (clk)
  begin
    if rising_edge(clk) then
      ctag_q <= ctag(ct_ra);
      cval_q <= cval(ct_ra);
    end if;
  end process;
  cd_wa <= idx * NW32 + fill;
  cd_we <= '1' when state = ST_FILL_WAIT and m_ack = '1' and bypass = '0'
           else '0';

  cdata_ram : process (clk)
  begin
    if rising_edge(clk) then
      if cd_we = '1' then cdata(cd_wa) <= m_din; end if;
      cd_q <= cdata(cd_ra);
    end if;
  end process;

  n_hit  <= std_logic_vector(hits);
  n_miss <= std_logic_vector(misses);

  process (clk)
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state  <= ST_IDLE;
        cval   <= (others => '0');
        m_req  <= '0';
        c_ack_i <= '0';
        hits   <= (others => '0');
        misses <= (others => '0');

      else
        c_ack_i <= '0';

        case state is

          when ST_IDLE =>
            if c_req = '1' and c_ack_i = '0' then
              idx   <= get_idx(c_addr);
              tag   <= get_tag(c_addr);
              woff  <= get_woff(c_addr);
              state <= ST_LOOK;
            end if;

          when ST_LOOK =>
            if bypass = '0' and cval_q = '1' and ctag_q = tag then
              if woff mod 2 = 0 then
                c_dout <= cd_q(31 downto 16);
              else
                c_dout <= cd_q(15 downto 0);
              end if;
              c_ack_i <= '1';
              hits   <= hits + 1;
              state  <= ST_IDLE;
            else
              misses <= misses + 1;
              -- When bypassing, fetch only the 32-bit word we need. Filling a
              -- whole line would be 4x slower and the CPU would crawl.
              if bypass = '1' then fill <= woff / 2; else fill <= 0; end if;
              state  <= ST_FILL_REQ;
            end if;

          when ST_FILL_REQ =>
            m_addr <= tag &
                      std_logic_vector(to_unsigned(idx, IDX_LOG)) &
                      std_logic_vector(to_unsigned(fill * 4, LINE_LOG));
            m_req  <= '1';
            state  <= ST_FILL_WAIT;

          when ST_FILL_WAIT =>
            if m_ack = '1' then
              -- The cdata_ram process does the actual write; grab the word
              -- here if it is the one the CPU asked for.
              if fill = woff / 2 then fill_w <= m_din; end if;
              m_req <= '0';
              if bypass = '1' then
                -- keep neither data nor tag, so the next read goes to SDRAM
                state <= ST_DONE;
              elsif fill + 1 >= NW32 then
                ctag(idx) <= tag;
                cval(idx) <= '1';
                state     <= ST_DONE;
              else
                fill  <= fill + 1;
                state <= ST_FILL_GAP;
              end if;
            end if;

          when ST_FILL_GAP =>
            -- Do not raise a request on the clock after an ack, so the
            -- arbiter cannot accept the same request twice.
            state <= ST_FILL_REQ;

          when ST_DONE =>
            if woff mod 2 = 0 then
              c_dout <= fill_w(31 downto 16);
            else
              c_dout <= fill_w(15 downto 0);
            end if;
            c_ack_i <= '1';
            state  <= ST_IDLE;

        end case;
      end if;
    end if;
  end process;

end architecture;
