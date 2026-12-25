// -----------------------------------------------------------------------------
// threshold: бинаризация результата свёртки.
//
//   y_o = 1, если conv_i > threshold_i, иначе 0.
//
// Сравнение знаковое: отрицательный отклик свёртки всегда даёт 0. Строгое
// «больше» выбрано, чтобы при threshold_i=0 однотонные области оставались 0.
//
// threshold_i действует сразу, без привязки к началу кадра, и должен быть
// синхронен clk_i. Латентность 1 такт.
// -----------------------------------------------------------------------------
module threshold (
    input  logic                clk_i       ,
    input  logic [7:0]          threshold_i ,

    input  logic                valid_i     ,
    input  logic signed [11:0]  conv_i      ,

    output logic                valid_o     ,
    output logic                y_o
);

    logic valid = 1'b0;
    logic y     = 1'b0;

    always_ff @(posedge clk_i) begin
        valid <= valid_i;
        y     <= valid_i && (conv_i > $signed({4'b0000, threshold_i}));
    end

    assign valid_o = valid;
    assign y_o     = y;

endmodule
