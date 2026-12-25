// Бинаризация: y_o = 1, если conv_i > threshold_i (сравнение знаковое).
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
