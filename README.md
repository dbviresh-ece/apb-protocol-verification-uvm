# APB Protocol Verification using SystemVerilog & UVM

UVM-based verification environment for an APB slave memory.

## Features
- APB slave RTL with PREADY and PSLVERR response
- UVM sequence item, sequence, driver, monitor, scoreboard, agent, environment and test
- Constrained-random write/read-back transactions
- Corner cases: PSTRB partial write and invalid-address PSLVERR
- SVA assertions for APB SETUP/ACCESS protocol rules
- Functional coverage for write/read and address ranges

## Results (EDA Playground, Cadence Xcelium)
- PASS = 11, FAIL = 0
- Functional coverage = 100%
- UVM_ERROR = 0

## Structure
- `rtl/apb_slave.sv` — APB slave design
- `tb/apb_if.sv` — APB interface
- `tb/testbench.sv` — complete UVM testbench with assertions and coverage
- `tb/uvm/` — split UVM class files
