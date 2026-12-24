`timescale 1ns/1ps
`include "uvm_macros.svh"
import uvm_pkg::*;

`include "apb_if.sv"

`ifndef APB_SEQ_ITEM_SV
`define APB_SEQ_ITEM_SV

class apb_seq_item extends uvm_sequence_item;
  rand bit [31:0] addr;
  rand bit [31:0] wdata;
  rand bit        write;
  rand bit [3:0]  strb;
       bit [31:0] rdata;
       bit        slverr;

  // Valid memory range: 256 words x 4 bytes, word aligned
  constraint c_addr  { addr inside {[32'h0 : 32'h3FC]}; addr[1:0] == 2'b00; }
  constraint c_strb  { if (!write) strb == 4'b0000; }

  `uvm_object_utils_begin(apb_seq_item)
    `uvm_field_int(addr,   UVM_ALL_ON)
    `uvm_field_int(wdata,  UVM_ALL_ON)
    `uvm_field_int(write,  UVM_ALL_ON)
    `uvm_field_int(strb,   UVM_ALL_ON)
    `uvm_field_int(rdata,  UVM_ALL_ON)
    `uvm_field_int(slverr, UVM_ALL_ON)
  `uvm_object_utils_end

  function new(string name = "apb_seq_item");
    super.new(name);
  endfunction
endclass

`endif

`ifndef APB_DRIVER_SV
`define APB_DRIVER_SV

class apb_driver extends uvm_driver #(apb_seq_item);
  `uvm_component_utils(apb_driver)

  virtual apb_if vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "virtual interface not set for driver")
  endfunction

  task run_phase(uvm_phase phase);
    apb_seq_item req;
    // Idle signals
    vif.psel <= 0; vif.penable <= 0; vif.pwrite <= 0;
    vif.paddr <= 0; vif.pwdata <= 0; vif.pstrb <= 0;
    forever begin
      seq_item_port.get_next_item(req);
      drive(req);
      seq_item_port.item_done();
    end
  endtask

  task drive(apb_seq_item req);
    // SETUP phase
    @(posedge vif.pclk);
    vif.paddr   <= req.addr;
    vif.pwdata  <= req.wdata;
    vif.pwrite  <= req.write;
    vif.pstrb   <= req.strb;
    vif.psel    <= 1;
    vif.penable <= 0;
    // ACCESS phase
    @(posedge vif.pclk);
    vif.penable <= 1;
    @(posedge vif.pclk);
    while (!vif.pready) @(posedge vif.pclk);
    // Done
    vif.psel <= 0; vif.penable <= 0; vif.pwrite <= 0;
    `uvm_info("DRV", $sformatf("%s addr=%h data=%h",
              req.write ? "WRITE" : "READ", req.addr,
              req.write ? req.wdata : vif.prdata), UVM_LOW)
  endtask
endclass

`endif

`ifndef APB_MONITOR_SV
`define APB_MONITOR_SV

class apb_monitor extends uvm_monitor;
  `uvm_component_utils(apb_monitor)

  virtual apb_if vif;
  uvm_analysis_port #(apb_seq_item) ap;
  covergroup apb_cg with function sample(bit write, bit [31:0] addr);
    cp_write: coverpoint write;
    cp_addr: coverpoint addr[9:2] { bins low={[0:63]}; bins mid={[64:191]}; bins high={[192:255]}; }
    cross cp_write, cp_addr;
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
    apb_cg = new();
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual apb_if)::get(this, "", "vif", vif))
      `uvm_fatal("NOVIF", "virtual interface not set for monitor")
  endfunction

  task run_phase(uvm_phase phase);
    apb_seq_item tr;
    forever begin
      @(posedge vif.pclk);
      // Completed transfer: ACCESS phase with PREADY
      if (vif.psel && vif.penable && vif.pready) begin
        tr = apb_seq_item::type_id::create("tr");
        tr.addr   = vif.paddr;
        tr.write  = vif.pwrite;
        tr.wdata  = vif.pwdata;
        tr.strb   = vif.pstrb;
        tr.rdata  = vif.prdata;
        tr.slverr = vif.pslverr;
        apb_cg.sample(tr.write, tr.addr);
        ap.write(tr);
        `uvm_info("MON", $sformatf("%s addr=%h data=%h err=%b",
                  tr.write ? "WRITE" : "READ", tr.addr,
                  tr.write ? tr.wdata : tr.rdata, tr.slverr), UVM_LOW)
      end
    end
  endtask
  function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("COV", $sformatf("APB coverage = %0.2f%%", $get_coverage()), UVM_LOW)
  endfunction
endclass

`endif

`ifndef APB_SCOREBOARD_SV
`define APB_SCOREBOARD_SV

class apb_scoreboard extends uvm_scoreboard;
  `uvm_component_utils(apb_scoreboard)

  uvm_analysis_imp #(apb_seq_item, apb_scoreboard) imp;

  bit [31:0] ref_mem [bit [31:0]];
  int pass_count = 0;
  int fail_count = 0;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    imp = new("imp", this);
  endfunction

  function void write(apb_seq_item tr);
    bit [31:0] expected;
    if (tr.slverr) begin
      `uvm_info("SCB", $sformatf("ERROR response addr=%h (expected for bad addr)", tr.addr), UVM_LOW)
      return;
    end
    if (tr.write) begin
      expected = ref_mem.exists(tr.addr) ? ref_mem[tr.addr] : 32'h0;
      for (int i = 0; i < 4; i++)
        if (tr.strb[i]) expected[i*8 +: 8] = tr.wdata[i*8 +: 8];
      ref_mem[tr.addr] = expected;
    end else begin
      expected = ref_mem.exists(tr.addr) ? ref_mem[tr.addr] : 32'h0;
      if (tr.rdata === expected) begin
        pass_count++;
        `uvm_info("SCB", $sformatf("PASS addr=%h data=%h", tr.addr, tr.rdata), UVM_LOW)
      end else begin
        fail_count++;
        `uvm_error("SCB", $sformatf("FAIL addr=%h expected=%h got=%h",
                                    tr.addr, expected, tr.rdata))
      end
    end
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("SCB", $sformatf("FINAL: PASS=%0d FAIL=%0d", pass_count, fail_count), UVM_NONE)
    if (fail_count == 0 && pass_count > 0)
      `uvm_info("SCB", "TEST PASSED", UVM_NONE)
    else
      `uvm_error("SCB", "TEST FAILED")
  endfunction
endclass

`endif

`ifndef APB_SEQUENCE_SV
`define APB_SEQUENCE_SV

// Write then read back the same addresses
class apb_write_read_seq extends uvm_sequence #(apb_seq_item);
  `uvm_object_utils(apb_write_read_seq)

  int num_trans = 10;

  function new(string name = "apb_write_read_seq");
    super.new(name);
  endfunction

  task body();
    apb_seq_item wr, rd;
    bit [31:0] addrs[$];

    // Writes
    repeat (num_trans) begin
      wr = apb_seq_item::type_id::create("wr");
      start_item(wr);
      if (!wr.randomize() with { write == 1; strb == 4'b1111; })
        `uvm_error("SEQ", "write randomize failed")
      finish_item(wr);
      addrs.push_back(wr.addr);
    end

    // Read back same addresses
    foreach (addrs[i]) begin
      rd = apb_seq_item::type_id::create("rd");
      start_item(rd);
      if (!rd.randomize() with { write == 0; addr == addrs[i]; })
        `uvm_error("SEQ", "read randomize failed")
      finish_item(rd);
    end
  endtask
endclass

`endif

`ifndef APB_AGENT_SV
`define APB_AGENT_SV


class apb_corner_seq extends uvm_sequence #(apb_seq_item);
  `uvm_object_utils(apb_corner_seq)
  function new(string name="apb_corner_seq"); super.new(name); endfunction
  task body();
    apb_seq_item tr;
    tr = apb_seq_item::type_id::create("tr");
    start_item(tr);
    if (!tr.randomize() with { write==1; addr==32'h20; wdata==32'hAABBCCDD; strb==4'b0011; })
      `uvm_error("SEQ","corner write failed")
    finish_item(tr);
    tr = apb_seq_item::type_id::create("tr");
    start_item(tr);
    if (!tr.randomize() with { write==0; addr==32'h20; })
      `uvm_error("SEQ","corner read failed")
    finish_item(tr);
    tr = apb_seq_item::type_id::create("tr");
    tr.c_addr.constraint_mode(0);
    start_item(tr);
    if (!tr.randomize() with { write==1; addr==32'h1000; strb==4'b1111; })
      `uvm_error("SEQ","error write failed")
    finish_item(tr);
  endtask
endclass

class apb_agent extends uvm_agent;
  `uvm_component_utils(apb_agent)

  apb_driver    drv;
  apb_monitor   mon;
  uvm_sequencer #(apb_seq_item) sqr;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    drv = apb_driver::type_id::create("drv", this);
    mon = apb_monitor::type_id::create("mon", this);
    sqr = uvm_sequencer#(apb_seq_item)::type_id::create("sqr", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    drv.seq_item_port.connect(sqr.seq_item_export);
  endfunction
endclass

`endif

`ifndef APB_ENV_SV
`define APB_ENV_SV

class apb_env extends uvm_env;
  `uvm_component_utils(apb_env)

  apb_agent      agt;
  apb_scoreboard scb;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    agt = apb_agent::type_id::create("agt", this);
    scb = apb_scoreboard::type_id::create("scb", this);
  endfunction

  function void connect_phase(uvm_phase phase);
    agt.mon.ap.connect(scb.imp);
  endfunction
endclass

`endif

`ifndef APB_TEST_SV
`define APB_TEST_SV

class apb_base_test extends uvm_test;
  `uvm_component_utils(apb_base_test)

  apb_env env;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = apb_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    uvm_top.print_topology();
  endfunction

  task run_phase(uvm_phase phase);
    apb_write_read_seq seq;
    phase.raise_objection(this);
    seq = apb_write_read_seq::type_id::create("seq");
    seq.start(env.agt.sqr);
    begin apb_corner_seq cseq; cseq=apb_corner_seq::type_id::create("cseq"); cseq.start(env.agt.sqr); end
    #100;
    phase.drop_objection(this);
  endtask
endclass

`endif


module apb_assertions (
  input logic pclk, presetn, psel, penable, pwrite, pready, pslverr,
  input logic [31:0] paddr
);
  // PENABLE only when PSEL is high
  a_penable_psel: assert property (@(posedge pclk) disable iff (!presetn)
    penable |-> psel) else $error("PENABLE without PSEL");

  // SETUP -> ACCESS next cycle
  a_setup_access: assert property (@(posedge pclk) disable iff (!presetn)
    (psel && !penable) |=> (psel && penable))
    else $error("SETUP not followed by ACCESS");

  // Address stable during ACCESS wait
  a_addr_stable: assert property (@(posedge pclk) disable iff (!presetn)
    (psel && penable && !pready) |=> $stable(paddr))
    else $error("PADDR changed during wait");

  // PSLVERR only in ACCESS phase
  a_slverr_access: assert property (@(posedge pclk) disable iff (!presetn)
    pslverr |-> (psel && penable && pready))
    else $error("PSLVERR outside ACCESS");
endmodule

module top_tb;
  logic pclk = 0;
  logic presetn = 0;
  always #5 pclk = ~pclk;
  apb_if vif (.pclk(pclk), .presetn(presetn));
  apb_slave dut (
    .pclk(pclk), .presetn(presetn),
    .paddr(vif.paddr), .psel(vif.psel), .penable(vif.penable),
    .pwrite(vif.pwrite), .pwdata(vif.pwdata), .pstrb(vif.pstrb),
    .prdata(vif.prdata), .pready(vif.pready), .pslverr(vif.pslverr)
  );
  apb_assertions u_assert (.pclk(pclk),.presetn(presetn),.psel(vif.psel),.penable(vif.penable),.pwrite(vif.pwrite),.pready(vif.pready),.pslverr(vif.pslverr),.paddr(vif.paddr));
  initial begin
    uvm_config_db#(virtual apb_if)::set(null, "*", "vif", vif);
    run_test("apb_base_test");
  end
  initial begin
    repeat (3) @(posedge pclk);
    presetn = 1;
  end
endmodule
