// -----------------------------------------------------------------------------
// video_proc: тракт обработки видео
//   RGB -> оттенки серого -> свёртка 3x3 -> порог
// на двух строчных буферах, без кадрового буфера.
//
// Вход:  на каждом такте pixel_clk_i - HS, VS и пиксель RGB. Положение активной
//        области задаётся параметрами таймингов (по умолчанию VGA 640x480@60:
//        строка 640+16+96+48, кадр 480+10+2+33, импульсы HS/VS активны нулём).
// Выход: y_o     - бинарный пиксель (1 - отклик свёртки больше порога);
//        valid_o - 1 только для (H_ACTIVE-2) x (V_ACTIVE-2) пикселей обрезанного
//                  кадра, в остальное время valid_o=0 и y_o=0;
//        hs_o/vs_o - входные HS/VS, задержанные на латентность конвейера.
//
// Латентность LATENCY тактов. Результат для пикселя (x-1, y-1) выходит через
// LATENCY тактов после входного пикселя (x, y): раньше окно 3x3 не собрать.
// Поэтому относительно hs_o/vs_o картинка сдвинута на 1 пиксель вправо и вниз.
//
// Сброса в задании нет: начальные значения регистров заданы при объявлении,
// а valid_o остаётся нулём до первого полного кадра (до фронта VS).
// -----------------------------------------------------------------------------
module video_proc #(
    parameter int H_ACTIVE = 640,
    parameter int H_SYNC   = 96,
    parameter int H_BP     = 48,
    parameter int V_ACTIVE = 480,
    parameter int V_SYNC   = 2,
    parameter int V_BP     = 33,
    parameter bit HS_POL   = 1'b0,              // активный уровень HS
    parameter bit VS_POL   = 1'b0               // активный уровень VS
) (
    input  logic        pixel_clk_i ,
    input  logic        hs_i        ,
    input  logic        vs_i        ,
    input  logic [7:0]  r_i         ,
    input  logic [7:0]  g_i         ,
    input  logic [7:0]  b_i         ,
    input  logic [7:0]  threshold_i ,

    output logic        pixel_clk_o ,
    output logic        hs_o        ,
    output logic        vs_o        ,
    output logic        y_o         ,
    output logic        valid_o
);

    localparam int X_WIDTH        = $clog2(H_ACTIVE);
    localparam int Y_WIDTH        = $clog2(V_ACTIVE);

    localparam int TIMING_LATENCY = 1;
    localparam int GRAY_LATENCY   = 2;
    localparam int CONV_LATENCY   = 4;
    localparam int THR_LATENCY    = 1;
    localparam int LATENCY        = TIMING_LATENCY + GRAY_LATENCY + CONV_LATENCY + THR_LATENCY;

    // ---------------------------------------------------------------------
    // Координаты пикселя
    // ---------------------------------------------------------------------
    logic                de;
    logic [X_WIDTH-1:0]  x;
    logic [Y_WIDTH-1:0]  y;
    logic [7:0]          r, g, b;

    video_timing #(
        .H_ACTIVE   (H_ACTIVE   ),
        .H_SYNC     (H_SYNC     ),
        .H_BP       (H_BP       ),
        .V_ACTIVE   (V_ACTIVE   ),
        .V_SYNC     (V_SYNC     ),
        .V_BP       (V_BP       ),
        .HS_POL     (HS_POL     ),
        .VS_POL     (VS_POL     )
    ) video_timing_inst (
        .clk_i      (pixel_clk_i),
        .hs_i       (hs_i       ),
        .vs_i       (vs_i       ),
        .r_i        (r_i        ),
        .g_i        (g_i        ),
        .b_i        (b_i        ),
        .de_o       (de         ),
        .x_o        (x          ),
        .y_o        (y          ),
        .r_o        (r          ),
        .g_o        (g          ),
        .b_o        (b          )
    );

    // ---------------------------------------------------------------------
    // 1. RGB -> оттенки серого
    // ---------------------------------------------------------------------
    logic [7:0]          gray;

    rgb2gray rgb2gray_inst (
        .clk_i      (pixel_clk_i),
        .r_i        (r          ),
        .g_i        (g          ),
        .b_i        (b          ),
        .gray_o     (gray       )
    );

    // Координаты задерживаются вместе с пикселем
    logic [GRAY_LATENCY-1:0]              de_dly = '0;
    logic [GRAY_LATENCY-1:0][X_WIDTH-1:0] x_dly;
    logic [GRAY_LATENCY-1:0][Y_WIDTH-1:0] y_dly;

    always_ff @(posedge pixel_clk_i) begin
        de_dly <= {de_dly[GRAY_LATENCY-2:0], de};
        x_dly  <= {x_dly [GRAY_LATENCY-2:0], x };
        y_dly  <= {y_dly [GRAY_LATENCY-2:0], y };
    end

    // ---------------------------------------------------------------------
    // 2. Свёртка 3x3
    // ---------------------------------------------------------------------
    logic                conv_valid;
    logic signed [11:0]  conv;

    conv3x3 #(
        .H_ACTIVE   (H_ACTIVE               ),
        .V_ACTIVE   (V_ACTIVE               )
    ) conv3x3_inst (
        .clk_i      (pixel_clk_i            ),
        .de_i       (de_dly[GRAY_LATENCY-1] ),
        .x_i        (x_dly [GRAY_LATENCY-1] ),
        .y_i        (y_dly [GRAY_LATENCY-1] ),
        .pix_i      (gray                   ),
        .valid_o    (conv_valid             ),
        .conv_o     (conv                   )
    );

    // ---------------------------------------------------------------------
    // 3. Порог
    // ---------------------------------------------------------------------
    threshold threshold_inst (
        .clk_i       (pixel_clk_i),
        .threshold_i (threshold_i),
        .valid_i     (conv_valid ),
        .conv_i      (conv       ),
        .valid_o     (valid_o    ),
        .y_o         (y_o        )
    );

    // ---------------------------------------------------------------------
    // Синхросигналы: задержка на всю длину конвейера
    // ---------------------------------------------------------------------
    logic [LATENCY-1:0]  hs_dly = {LATENCY{~HS_POL}};
    logic [LATENCY-1:0]  vs_dly = {LATENCY{~VS_POL}};

    always_ff @(posedge pixel_clk_i) begin
        hs_dly <= {hs_dly[LATENCY-2:0], hs_i};
        vs_dly <= {vs_dly[LATENCY-2:0], vs_i};
    end

    assign hs_o        = hs_dly[LATENCY-1];
    assign vs_o        = vs_dly[LATENCY-1];
    assign pixel_clk_o = pixel_clk_i;

endmodule
