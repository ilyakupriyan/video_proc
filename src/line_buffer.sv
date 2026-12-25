// -----------------------------------------------------------------------------
// line_buffer: строчный буфер на простой двухпортовой памяти
// (порт A - запись, порт B - синхронное чтение, задержка 1 такт).
//
// Шаблон распознаётся синтезаторами как блочная память (BRAM).
// Чтение и запись одного адреса в одном такте в тракте не встречаются.
// -----------------------------------------------------------------------------
module line_buffer #(
    parameter  int DATA_WIDTH = 8,
    parameter  int DEPTH      = 640,
    localparam int ADDR_WIDTH = $clog2(DEPTH)
) (
    input  logic                  clk_i   ,

    input  logic                  we_i    ,
    input  logic [ADDR_WIDTH-1:0] waddr_i ,
    input  logic [DATA_WIDTH-1:0] wdata_i ,

    input  logic                  re_i    ,
    input  logic [ADDR_WIDTH-1:0] raddr_i ,
    output logic [DATA_WIDTH-1:0] rdata_o
);

    logic [DATA_WIDTH-1:0] mem [DEPTH];

    always_ff @(posedge clk_i)
        if (we_i)
            mem[waddr_i] <= wdata_i;

    always_ff @(posedge clk_i)
        if (re_i)
            rdata_o <= mem[raddr_i];

endmodule
