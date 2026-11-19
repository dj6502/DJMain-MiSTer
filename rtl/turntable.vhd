-- ---------------------------------------------------------------------------
-- Turntable
--
-- The real turntable is an 8-bit rotary encoder: turning it moves the count up
-- or down, and the count wraps from 255 back to 0. The CPU never sees that raw
-- count directly.
--
-- Every time the CPU reads 0x5E0002:
--   1. take the difference from the count at the previous read (handling wrap)
--   2. multiply that difference by 70 and add it to a 16-bit accumulator
--   3. return the high byte of the accumulator
-- So what the CPU sees is a coarsened "how far it has turned": one encoder step
-- is worth 70/256 = 0.27 of the returned unit.
--
-- This rule was measured on MAME 0.289 over 2,301 reads.
--
-- The read strobe (rd) is asserted one clock before the CPU consumes the value;
-- the value settles on the clock after rd.
-- ---------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity turntable is
  port (
    clk   : in  std_logic;
    reset : in  std_logic;

    sel   : in  std_logic;                      -- 0 = 1P, 1 = 2P
    dial0 : in  std_logic_vector(7 downto 0);   -- raw encoder count, 1P
    dial1 : in  std_logic_vector(7 downto 0);   -- raw encoder count, 2P

    rd    : in  std_logic;                      -- read strobe, one clock
    pos   : out std_logic_vector(7 downto 0)    -- value returned to the CPU
  );
end entity;

architecture rtl of turntable is
  type acc_t  is array (0 to 1) of unsigned(15 downto 0);
  type last_t is array (0 to 1) of unsigned(7 downto 0);
  signal acc  : acc_t  := (others => (others => '0'));
  signal last : last_t := (others => (others => '0'));
begin

  process (clk)
    variable ti   : integer range 0 to 1;
    variable dial : unsigned(7 downto 0);
    variable dlt  : signed(9 downto 0);
    variable nacc : unsigned(15 downto 0);
  begin
    if rising_edge(clk) then
      if reset = '1' then
        acc  <= (others => (others => '0'));
        last <= (others => (others => '0'));
        pos  <= (others => '0');

      elsif rd = '1' then
        if sel = '0' then
          ti := 0; dial := unsigned(dial0);
        else
          ti := 1; dial := unsigned(dial1);
        end if;

        dlt := signed(resize(dial, 10)) - signed(resize(last(ti), 10));
        if dlt < -128 then dlt := dlt + 256; end if;
        if dlt >  128 then dlt := dlt - 256; end if;

        nacc := acc(ti) + unsigned(std_logic_vector(resize(dlt * to_signed(70, 8), 16)));

        acc(ti)  <= nacc;
        last(ti) <= dial;
        pos      <= std_logic_vector(nacc(15 downto 8));
      end if;
    end if;
  end process;

end architecture;
