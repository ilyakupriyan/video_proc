// Y = 0.2989*R + 0.5870*G + 0.1140*B ~ (77*R + 150*G + 29*B + 128) / 256
module rgb2gray (
    input  logic        clk_i  ,
    input  logic [7:0]  r_i    ,
    input  logic [7:0]  g_i    ,
    input  logic [7:0]  b_i    ,
    output logic [7:0]  gray_o
);

    logic [15:0] r, g, b;
    logic [15:0] r_mul, g_mul, b_mul;
    logic [15:0] sum;

    assign r = {8'd0, r_i};
    assign g = {8'd0, g_i};
    assign b = {8'd0, b_i};

    always_ff @(posedge clk_i) begin
        r_mul <= (r << 6) + (r << 3) + (r << 2) + r;
        g_mul <= (g << 7) + (g << 4) + (g << 2) + (g << 1);
        b_mul <= (b << 5) - (b << 1) - b;
    end

    assign sum = r_mul + g_mul + b_mul + 16'd128;

    always_ff @(posedge clk_i)
        gray_o <= 8'(sum >> 8);

endmodule
