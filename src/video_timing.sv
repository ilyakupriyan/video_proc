// -----------------------------------------------------------------------------
// video_timing: восстановление координат пикселя по HS/VS.
//
// Во входном интерфейсе нет сигнала data enable, поэтому активная область
// отсчитывается от передних фронтов синхроимпульсов по известным таймингам:
//   строка: | H_SYNC | H_BP | H_ACTIVE | front porch |
//   кадр:   | V_SYNC | V_BP | V_ACTIVE | front porch |
// Front porch задавать не нужно: счётчики перезапускаются следующим фронтом.
//
// Фронт VS может совпадать с фронтом HS или приходить позже него, но до
// следующего фронта HS: номер строки считается по фронтам HS после фронта VS.
//
// Сброса в задании нет: до первого фронта VS счётчик строк стоит в V_END,
// то есть «вне кадра», и de_o=0.
//
// Латентность 1 такт (r_i -> r_o и координаты к нему).
// -----------------------------------------------------------------------------
module video_timing #(
    parameter int H_ACTIVE = 640,
    parameter int H_SYNC   = 96,
    parameter int H_BP     = 48,
    parameter int V_ACTIVE = 480,
    parameter int V_SYNC   = 2,
    parameter int V_BP     = 33,
    parameter bit HS_POL   = 1'b0,              // активный уровень HS
    parameter bit VS_POL   = 1'b0,              // активный уровень VS

    localparam int X_WIDTH = $clog2(H_ACTIVE),
    localparam int Y_WIDTH = $clog2(V_ACTIVE)
) (
    input  logic                clk_i ,
    input  logic                hs_i  ,
    input  logic                vs_i  ,
    input  logic [7:0]          r_i   ,
    input  logic [7:0]          g_i   ,
    input  logic [7:0]          b_i   ,

    output logic                de_o  ,         // пиксель активной области
    output logic [X_WIDTH-1:0]  x_o   ,         // координаты, валидны при de_o=1
    output logic [Y_WIDTH-1:0]  y_o   ,
    output logic [7:0]          r_o   ,
    output logic [7:0]          g_o   ,
    output logic [7:0]          b_o
);

    localparam int H_START = H_SYNC + H_BP;
    localparam int H_END   = H_START + H_ACTIVE;
    localparam int V_START = V_SYNC + V_BP;
    localparam int V_END   = V_START + V_ACTIVE;

    localparam int H_WIDTH = $clog2(H_END + 1);
    localparam int V_WIDTH = $clog2(V_END + 1);

    logic               hs_q  = ~HS_POL;
    logic               vs_q  = ~VS_POL;
    logic [H_WIDTH-1:0] h_cnt = H_WIDTH'(H_END);    // тактов от фронта HS
    logic [V_WIDTH-1:0] v_cnt = V_WIDTH'(V_END);    // строк от фронта VS

    logic               hs_start;
    logic               vs_start;

    assign hs_start = (hs_i == HS_POL) && (hs_q != HS_POL);
    assign vs_start = (vs_i == VS_POL) && (vs_q != VS_POL);

    // Счётчики насыщаются в *_END и ждут следующего синхроимпульса
    always_ff @(posedge clk_i) begin
        hs_q <= hs_i;
        vs_q <= vs_i;

        if (hs_start)
            h_cnt <= '0;
        else if (h_cnt != H_WIDTH'(H_END))
            h_cnt <= h_cnt + 1'b1;

        if (vs_start)
            v_cnt <= '0;
        else if (hs_start && v_cnt != V_WIDTH'(V_END))
            v_cnt <= v_cnt + 1'b1;
    end

    always_ff @(posedge clk_i) begin
        r_o <= r_i;
        g_o <= g_i;
        b_o <= b_i;
    end

    assign de_o = (h_cnt >= H_WIDTH'(H_START)) && (h_cnt < H_WIDTH'(H_END)) &&
                  (v_cnt >= V_WIDTH'(V_START)) && (v_cnt < V_WIDTH'(V_END));

    assign x_o  = X_WIDTH'(h_cnt - H_WIDTH'(H_START));
    assign y_o  = Y_WIDTH'(v_cnt - V_WIDTH'(V_START));

endmodule
