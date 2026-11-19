-- ---------------------------------------------------------------------------
-- Checks that the ROM set and the disk image belong together
--
-- A DJMain board does not run on its ROMs alone: it is paired with a hard disk
-- holding the song data. A mismatched pair (2nd MIX ROMs with a 4th MIX disk,
-- say) either hangs part way through boot or appears to run while producing
-- garbage. That is hard to diagnose, so it is rejected here before boot.
--
-- The check itself is simple: once a disk is mounted, read LBA 0 (one raw
-- 512-byte sector) and compare its CRC32 against the value the MRA supplied.
-- On MiSTer that value is the four bytes of <rom index="1"> in the MRA.
--
-- An expected value of 0 disables the check (for an MRA that carries no value).
--
-- The CRC32 is the reflected variant used by zip and PNG:
--   crc = 0xFFFFFFFF
--   per byte: crc ^= b, then 8x crc = (crc >> 1) xor (0xEDB88320 if crc bit0)
--   finally crc xor 0xFFFFFFFF
--
-- Byte order is the same as in sd_disk: an arriving 16-bit word w has its low
-- byte first, so feed w(7 downto 0) then w(15 downto 8).
--
-- Until the check finishes, requests from the IDE core are held off (the CPU is
-- also held outside this module). Afterwards this becomes plain wiring.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity disk_check is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    -- expected value from the MRA; 0 disables the check
    crc_exp : in  std_logic_vector(31 downto 0);

    mounted : in  std_logic;

    i_lba  : in  std_logic_vector(27 downto 0);
    i_req  : in  std_logic;
    i_data : out std_logic_vector(15 downto 0);
    i_wr   : out std_logic;
    i_done : out std_logic;

    s_lba  : out std_logic_vector(27 downto 0);
    s_req  : out std_logic;
    s_data : in  std_logic_vector(15 downto 0);
    s_wr   : in  std_logic;
    s_done : in  std_logic;

    done : out std_logic;   -- check finished, pass or fail
    bad  : out std_logic;   -- did not match
    crc  : out std_logic_vector(31 downto 0)   -- the value actually computed
  );
end entity;

architecture rtl of disk_check is

  constant POLY : std_logic_vector(31 downto 0) := x"EDB88320";

  type state_t is (ST_WAIT, ST_REQ, ST_RECV, ST_CMP, ST_GAP, ST_PASS);
  signal state : state_t := ST_WAIT;

  signal acc     : std_logic_vector(31 downto 0) := (others => '1');
  signal nword   : integer range 0 to 256 := 0;
  signal mnt_d   : std_logic := '0';
  signal s_req_i : std_logic := '0';

  function crc_byte (c : std_logic_vector(31 downto 0);
                     b : std_logic_vector(7 downto 0))
    return std_logic_vector is
    variable v : std_logic_vector(31 downto 0);
  begin
    v := c xor (x"000000" & b);
    for i in 0 to 7 loop
      if v(0) = '1' then
        v := ('0' & v(31 downto 1)) xor POLY;
      else
        v := '0' & v(31 downto 1);
      end if;
    end loop;
    return v;
  end function;

begin

  -- Pass everything through once checked; until then, swallow the IDE core's
  -- requests
  s_lba  <= i_lba when state = ST_PASS else (others => '0');
  s_req  <= i_req when state = ST_PASS else s_req_i;
  i_data <= s_data;
  i_wr   <= s_wr   when state = ST_PASS else '0';
  i_done <= s_done when state = ST_PASS else '0';

  crc <= not acc;

  process (clk)
    variable v : std_logic_vector(31 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        state   <= ST_WAIT;
        acc     <= (others => '1');
        nword   <= 0;
        s_req_i <= '0';
        mnt_d   <= '0';
        done    <= '0';
        bad     <= '0';

      else
        mnt_d <= mounted;

        case state is

          when ST_WAIT =>
            -- an expected value of 0 skips the check entirely
            if crc_exp = x"00000000" then
              done  <= '1';
              state <= ST_PASS;
            elsif mounted = '1' and mnt_d = '0' then
              acc     <= (others => '1');
              nword   <= 0;
              s_req_i <= '1';
              state   <= ST_REQ;
            end if;

          when ST_REQ =>
            state <= ST_RECV;

          when ST_RECV =>
            if s_wr = '1' and nword < 256 then
              v   := crc_byte(acc, s_data(7 downto 0));
              acc <= crc_byte(v,   s_data(15 downto 8));
              nword <= nword + 1;
            end if;
            if s_done = '1' then
              s_req_i <= '0';
              state   <= ST_CMP;
            end if;

          when ST_CMP =>
            done <= '1';
            if (not acc) = crc_exp then bad <= '0'; else bad <= '1'; end if;
            state <= ST_GAP;

          when ST_GAP =>
            -- After d_done, sd_disk waits for d_req to fall. It returns to
            -- ST_IDLE on the clock after s_req_i drops.
            state <= ST_PASS;

          when ST_PASS =>
            null;

        end case;
      end if;
    end if;
  end process;

end architecture;
