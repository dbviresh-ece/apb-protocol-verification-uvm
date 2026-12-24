// APB slave memory: 256 x 32-bit, byte-addressed, PSTRB support
module apb_slave #(
  parameter int ADDR_WIDTH = 32,
  parameter int DATA_WIDTH = 32,
  parameter int MEM_DEPTH  = 256
)(
  input  logic                  pclk,
  input  logic                  presetn,
  input  logic [ADDR_WIDTH-1:0] paddr,
  input  logic                  psel,
  input  logic                  penable,
  input  logic                  pwrite,
  input  logic [DATA_WIDTH-1:0] pwdata,
  input  logic [3:0]            pstrb,
  output logic [DATA_WIDTH-1:0] prdata,
  output logic                  pready,
  output logic                  pslverr
);
  logic [DATA_WIDTH-1:0] mem [MEM_DEPTH];

  // Word index from byte address
  wire [7:0] word_addr = paddr[9:2];
  wire addr_valid = (paddr < (MEM_DEPTH * 4));
  wire access = psel & penable;

  assign pready  = 1'b1;                 // No wait states in Step 1
  assign pslverr = access & ~addr_valid; // Error only in ACCESS phase
  assign prdata  = mem[word_addr];       // APB read data valid in ACCESS phase

  always_ff @(posedge pclk or negedge presetn) begin
    if (access && addr_valid && pwrite) begin
        for (int i = 0; i < 4; i++) begin
          if (pstrb[i])
            mem[word_addr][i*8 +: 8] <= pwdata[i*8 +: 8];
        end
    end
  end
endmodule
