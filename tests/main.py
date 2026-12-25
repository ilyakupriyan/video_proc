"""
cocotb-тесты тракта video_proc: RGB -> оттенки серого -> свёртка 3x3 -> порог.

Запуск из cctb_bld:
    make run TOPLEVEL=video_proc
    THRESHOLD=100 make run TOPLEVEL=video_proc TESTCASE=test_picture

THRESHOLD - порог для test_picture (0..255, по умолчанию 64).

Тест подаёт видеопоток с HS/VS и на каждом такте сравнивает hs_o, vs_o,
valid_o и y_o с Python-моделью, то есть проверяет и данные, и положение
каждого пикселя. Размер кадра и тайминги берутся из параметров DUT.

Код совместим с Python 3.6 (cocotb 1.9.2 в cctb_bld).
"""

import os
import random
from collections import deque

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

H_FP = 16               # front porch: DUT его не знает, значение может быть любым
V_FP = 10               # (H_FP не меньше LATENCY: порог меняется между строками)
GRAY_LATENCY = 3        # тактов от входного пикселя до внутреннего сигнала gray


def rgb2gray(r, g, b):
    """Целочисленная аппроксимация из src/rgb2gray.sv."""
    return (77 * r + 150 * g + 29 * b + 128) >> 8


def convolve(gray):
    """Свёртка с обрезкой краёв: out[y][x] - отклик для центра (x+1, y+1)."""
    kernel = ((-1, -1, -1), (-1, 8, -1), (-1, -1, -1))
    out = []
    for y in range(len(gray) - 2):
        rows = [(kernel[j][i], i, gray[y + j]) for j in range(3) for i in range(3)]
        out.append([sum(k * row[x + i] for k, i, row in rows)
                    for x in range(len(gray[0]) - 2)])
    return out


def model(img):
    return convolve([[rgb2gray(*p) for p in row] for row in img])


class VideoTB(object):
    def __init__(self, dut):
        self.dut = dut
        for name in ("H_ACTIVE", "H_SYNC", "H_BP", "V_ACTIVE", "V_SYNC", "V_BP",
                     "HS_POL", "VS_POL", "LATENCY"):
            setattr(self, name.lower(), int(getattr(dut, name).value))
        self.w, self.h = self.h_active, self.v_active
        self.h_start = self.h_sync + self.h_bp
        self.v_start = self.v_sync + self.v_bp
        self.h_total = self.h_start + self.w + H_FP
        self.v_total = self.v_start + self.h + V_FP
        self.expected = deque()     # (hs, vs, valid, y) для тактов, ещё не вышедших из конвейера
        self.gray_in = None         # deque входных пикселей для проверки gray
        self.gray_checked = 0
        self.driven = {}
        self.received = []          # принятые биты y_o текущего кадра

    async def start(self):
        self.drive("hs_i", 1 - self.hs_pol)
        self.drive("vs_i", 1 - self.vs_pol)
        self.drive_rgb((0, 0, 0))
        self.drive("threshold_i", 0)
        cocotb.start_soon(Clock(self.dut.pixel_clk_i, 10, units="ns").start())
        await self.idle(self.latency + 2)

    def drive(self, name, value):
        if self.driven.get(name) != value:      # лишние записи заметно тормозят симуляцию
            self.driven[name] = value
            getattr(self.dut, name).value = value

    def drive_rgb(self, rgb):
        for name, value in zip(("r_i", "g_i", "b_i"), rgb):
            self.drive(name, value)

    async def tick(self, hs, vs, rgb, valid=0, y=0, active=False):
        """Один такт: проверить выходы, затем выставить входы. hs/vs: 1 = импульс активен."""
        dut = self.dut
        await FallingEdge(dut.pixel_clk_i)
        if len(self.expected) == self.latency:
            want = self.expected.popleft()
            got = (int(dut.hs_o.value), int(dut.vs_o.value), int(dut.valid_o.value), int(dut.y_o.value))
            assert got == want, \
                "(hs_o, vs_o, valid_o, y_o) = %s, ожидалось %s; принято пикселей кадра: %d" % (
                    got, want, len(self.received))
            if got[2]:
                self.received.append(got[3])
        if self.gray_in is not None:
            if len(self.gray_in) == GRAY_LATENCY:
                self.check_gray(self.gray_in.popleft())
            self.gray_in.append(rgb if active else None)

        hs = hs if self.hs_pol else 1 - hs
        vs = vs if self.vs_pol else 1 - vs
        self.drive("hs_i", hs)
        self.drive("vs_i", vs)
        self.drive_rgb(rgb)
        self.expected.append((hs, vs, valid, y))

    def check_gray(self, rgb):
        if rgb is None:
            return
        got = int(self.dut.gray.value)
        exact = 0.2989 * rgb[0] + 0.5870 * rgb[1] + 0.1140 * rgb[2]
        assert abs(got - exact) < 1, "RGB=%s: gray=%d, по формуле %.2f" % (rgb, got, exact)
        self.gray_checked += 1

    async def idle(self, cycles):
        for _ in range(cycles):
            await self.tick(0, 0, (0, 0, 0))

    async def send_frame(self, img, threshold, vs_offset=0, lines=None):
        """
        Подать кадр и проверить выход на каждом такте.

        threshold - число или список порогов по строкам кадра;
        vs_offset - задержка фронтов VS относительно фронта HS, тактов;
        lines     - (первая, последняя+1) строки развёртки, если нужен неполный кадр.
        Возвращает (отклики свёртки, принятые биты y_o).
        """
        conv = model(img)
        self.received = []
        first, last = lines or (0, self.v_total)
        locked = first == 0                     # без фронта VS тракт обязан молчать
        for line in range(first, last):
            y = line - self.v_start
            in_frame = 0 <= y < self.h
            thr = threshold
            if isinstance(threshold, list):
                thr = threshold[y] if in_frame else 0
            self.drive("threshold_i", thr)
            blank = tuple(random.randrange(256) for _ in range(3))      # мусор вне кадра
            for pos in range(self.h_total):
                x = pos - self.h_start
                vs_pos = line * self.h_total + pos - vs_offset
                hs = int(pos < self.h_sync)
                vs = int(locked and 0 <= vs_pos < self.v_sync * self.h_total)
                if in_frame and 0 <= x < self.w:
                    # окно собирается с приходом своего правого нижнего пикселя
                    valid = int(locked and x >= 2 and y >= 2)
                    bit = int(valid and conv[y - 2][x - 2] > thr)
                    await self.tick(hs, vs, img[y][x], valid, bit, True)
                else:
                    await self.tick(hs, vs, blank)
        return conv, self.received

    def random_image(self, contrast):
        """Шум с заданным размахом вокруг случайного цвета."""
        base = [random.randint(0, 255 - contrast) for _ in range(3)]
        return [[tuple(c + random.randint(0, contrast) for c in base)
                 for _ in range(self.w)] for _ in range(self.h)]

    def flat_image(self, rgb):
        return [[rgb] * self.w for _ in range(self.h)]

    def check_size(self, received):
        size = (self.w - 2) * (self.h - 2)
        assert len(received) == size, "принято %d пикселей, ожидалось %d" % (len(received), size)


# =============================================================================
# Тесты
# =============================================================================

@cocotb.test()
async def test_start_without_vsync(dut):
    """
    Включение посреди кадра: до первого фронта VS valid_o=0. Затем оборванный
    кадр и сразу за ним полный - полный обрабатывается верно.
    """
    tb = VideoTB(dut)
    await tb.start()
    middle = tb.v_start + tb.h // 2
    _, received = await tb.send_frame(tb.random_image(255), 0, lines=(middle, middle + 5))
    assert not received
    await tb.send_frame(tb.random_image(255), 0, lines=(0, tb.v_start + 5))
    _, received = await tb.send_frame(tb.random_image(255), 0)
    tb.check_size(received)


@cocotb.test()
async def test_grayscale(dut):
    """Сигнал gray отличается от точной формулы Y меньше чем на 1 градацию."""
    tb = VideoTB(dut)
    await tb.start()
    img = tb.random_image(255)
    levels = (0, 1, 127, 128, 254, 255)
    corners = [(r, g, b) for r in levels for g in levels for b in levels]
    for i, rgb in enumerate(corners[:tb.w * tb.h]):
        img[i // tb.w][i % tb.w] = rgb
    tb.gray_in = deque()
    await tb.send_frame(img, 128)
    assert tb.gray_checked == tb.w * tb.h


@cocotb.test()
async def test_random_frames(dut):
    """
    Случайные кадры подряд. Порог берётся равным одному из откликов свёртки,
    чтобы проверить границу сравнения. Фронт VS совпадает с фронтом HS или
    приходит в начале активной части строки.
    """
    tb = VideoTB(dut)
    await tb.start()
    for contrast, vs_offset in ((255, 0), (20, tb.h_start)):
        img = tb.random_image(contrast)
        candidates = [c for row in model(img) for c in row if 0 <= c <= 255]
        threshold = random.choice(candidates) if candidates else 128
        _, received = await tb.send_frame(img, threshold, vs_offset)
        tb.check_size(received)
        dut._log.info("Размах %d, порог %d: единиц %d из %d",
                      contrast, threshold, sum(received), len(received))


@cocotb.test()
async def test_threshold_control(dut):
    """Порог управляется с порта на ходу: в каждой строке кадра он свой."""
    tb = VideoTB(dut)
    await tb.start()
    thresholds = [0, 255, 0, 255] + [random.randrange(256) for _ in range(tb.h - 4)]
    _, received = await tb.send_frame(tb.random_image(60), thresholds)
    tb.check_size(received)


@cocotb.test()
async def test_flat_and_dot(dut):
    """Однотонный кадр даёт одни нули даже при пороге 0; яркая точка - ровно одну единицу."""
    tb = VideoTB(dut)
    await tb.start()
    img = tb.flat_image((200, 100, 50))
    _, received = await tb.send_frame(img, 0)
    tb.check_size(received)
    assert sum(received) == 0

    x, y = random.randint(1, tb.w - 2), random.randint(1, tb.h - 2)
    img[y][x] = (255, 255, 255)
    _, received = await tb.send_frame(img, 0)
    assert [i for i, bit in enumerate(received) if bit] == [(y - 1) * (tb.w - 2) + x - 1], \
        "точка (%d, %d) должна дать единицу только в своём пикселе" % (x, y)


@cocotb.test()
async def test_picture(dut):
    """Наглядный прогон: вход сохраняется в picture_in.ppm, выход - в picture_out.pgm."""
    threshold = int(os.environ.get("THRESHOLD", "").strip() or "64", 0)
    assert 0 <= threshold <= 255, "THRESHOLD=%d: нужно число от 0 до 255" % threshold
    tb = VideoTB(dut)
    await tb.start()

    w, h = tb.w, tb.h
    img = [[(40, 60 + 60 * y // h, 120) for _ in range(w)] for y in range(h)]
    for y in range(h):
        for x in range(w):
            if w // 10 <= x < w * 4 // 10 and h // 5 <= y < h * 3 // 5:
                img[y][x] = (220, 60, 40)                                   # прямоугольник
            if (x - w * 7 // 10) ** 2 + (y - h // 2) ** 2 < (h // 4) ** 2:
                img[y][x] = (240, 220, 80)                                  # круг
            if abs(x * h - (h - y) * w) < w * h // 100:
                img[y][x] = (230, 230, 230)                                 # диагональ

    _, received = await tb.send_frame(img, threshold)
    tb.check_size(received)

    with open("picture_in.ppm", "wb") as f:
        f.write(b"P6 %d %d 255\n" % (w, h) + bytes(c for row in img for p in row for c in p))
    with open("picture_out.pgm", "wb") as f:
        f.write(b"P5 %d %d 255\n" % (w - 2, h - 2) + bytes(255 * bit for bit in received))
    dut._log.info("Порог %d: единиц %d из %d; картинки: %s/picture_{in.ppm,out.pgm}",
                  threshold, sum(received), len(received), os.getcwd())
