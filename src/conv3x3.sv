// -----------------------------------------------------------------------------
// conv3x3: свёртка 3x3 с ядром
//   -1 -1 -1
//   -1  8 -1
//   -1 -1 -1
// на двух строчных буферах (кадровый буфер не нужен).
//
// Когда на вход приходит пиксель (x, y), из буферов по адресу x читаются
// пиксели (x, y-1) и (x, y-2); вместе они дают правый столбец окна. Затем
// буферы сдвигаются на строку: line1[x] <= line0[x], line0[x] <= pix.
//
// Результат для центра окна (x-1, y-1) выдаётся только при x >= 2 и y >= 2,
// то есть когда всё окно внутри кадра. Так кадр обрезается на 1 пиксель с
// каждой стороны: (H_ACTIVE-2) x (V_ACTIVE-2).
//
// Диапазон результата -2040..2040, знаковые 12 бит. Латентность 4 такта.
// -----------------------------------------------------------------------------
module conv3x3 #(
    parameter  int H_ACTIVE = 640,
    parameter  int V_ACTIVE = 480,
    localparam int X_WIDTH  = $clog2(H_ACTIVE),
    localparam int Y_WIDTH  = $clog2(V_ACTIVE)
) (
    input  logic                clk_i   ,

    input  logic                de_i    ,
    input  logic [X_WIDTH-1:0]  x_i     ,
    input  logic [Y_WIDTH-1:0]  y_i     ,
    input  logic [7:0]          pix_i   ,

    output logic                valid_o ,
    output logic signed [11:0]  conv_o
);

    // ---------------------------------------------------------------------
    // Такт 1: чтение строчных буферов
    // ---------------------------------------------------------------------
    logic               de_q    = 1'b0;
    logic               valid_q = 1'b0;
    logic [X_WIDTH-1:0] x_q;
    logic [7:0]         pix_q;                  // строка y
    logic [7:0]         line0_rd;               // строка y-1
    logic [7:0]         line1_rd;               // строка y-2

    always_ff @(posedge clk_i) begin
        de_q    <= de_i;
        valid_q <= de_i && (x_i >= X_WIDTH'(2)) && (y_i >= Y_WIDTH'(2));
        x_q     <= x_i;
        pix_q   <= pix_i;
    end

    // Запись идёт на такт позже чтения, поэтому адреса портов всегда разные
    line_buffer #(
        .DATA_WIDTH (8          ),
        .DEPTH      (H_ACTIVE   )
    ) line0_inst (
        .clk_i      (clk_i      ),
        .we_i       (de_q       ),
        .waddr_i    (x_q        ),
        .wdata_i    (pix_q      ),
        .re_i       (de_i       ),
        .raddr_i    (x_i        ),
        .rdata_o    (line0_rd   )
    );

    line_buffer #(
        .DATA_WIDTH (8          ),
        .DEPTH      (H_ACTIVE   )
    ) line1_inst (
        .clk_i      (clk_i      ),
        .we_i       (de_q       ),
        .waddr_i    (x_q        ),
        .wdata_i    (line0_rd   ),
        .re_i       (de_i       ),
        .raddr_i    (x_i        ),
        .rdata_o    (line1_rd   )
    );

    // ---------------------------------------------------------------------
    // Такт 2: окно 3x3. Индекс [2] - самый новый (правый) столбец
    // ---------------------------------------------------------------------
    logic [2:0][7:0]    top;                    // строка y-2
    logic [2:0][7:0]    mid;                    // строка y-1
    logic [2:0][7:0]    bot;                    // строка y
    logic               win_valid = 1'b0;

    always_ff @(posedge clk_i) begin
        win_valid <= valid_q;
        if (de_q) begin
            top <= {line1_rd, top[2:1]};
            mid <= {line0_rd, mid[2:1]};
            bot <= {pix_q,    bot[2:1]};
        end
    end

    // ---------------------------------------------------------------------
    // Такт 3: сумма восьми соседей
    // ---------------------------------------------------------------------
    logic [10:0]        around;                 // до 8*255 = 2040
    logic [7:0]         center;
    logic               sum_valid = 1'b0;

    always_ff @(posedge clk_i) begin
        sum_valid <= win_valid;
        center    <= mid[1];
        around    <= 11'(top[0]) + 11'(top[1]) + 11'(top[2]) +
                     11'(mid[0])               + 11'(mid[2]) +
                     11'(bot[0]) + 11'(bot[1]) + 11'(bot[2]);
    end

    // ---------------------------------------------------------------------
    // Такт 4: 8*центр - сумма соседей
    // ---------------------------------------------------------------------
    logic               valid = 1'b0;

    always_ff @(posedge clk_i) begin
        valid  <= sum_valid;
        conv_o <= $signed({1'b0, center, 3'b000}) - $signed({1'b0, around});
    end

    assign valid_o = valid;

endmodule
