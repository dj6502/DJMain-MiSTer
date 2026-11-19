-- Types shared by the SDRAM arbiter
library ieee;
use ieee.std_logic_1164.all;

package sdram_pkg is
  -- 0=tiles 1=sprites 2=sound0 3=sound1 4=CPU fetch 5=CPU data
  -- Lower number wins. Video comes first because a scanline is a hard deadline.
  -- Sound has a whole sample of slack (about 2000 clocks at 96MHz). The CPU is
  -- last: making it wait only slows it down, it never breaks anything.
  -- The CPU has two ports because an instruction fetch (cache fill) and a data
  -- access (the wave RAM window, or a ROM read-through) can be outstanding at
  -- the same time.
  constant NPORT : integer := 6;
  constant P_CPU_I : integer := 4;
  constant P_CPU_D : integer := 5;
  type addr_arr is array (0 to NPORT-1) of std_logic_vector(24 downto 0);
  type d16_arr  is array (0 to NPORT-1) of std_logic_vector(15 downto 0);
  type d32_arr  is array (0 to NPORT-1) of std_logic_vector(31 downto 0);
end package;
