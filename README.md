# video_proc

Тракт обработки видео на строчных буферах, без кадрового буфера:
RGB → оттенки серого → свёртка 3×3 → порог. Плюс cocotb-тесты тракта
`video_proc`.

```text
src/video_timing.sv  координаты пикселя по HS/VS
src/rgb2gray.sv      RGB -> оттенки серого на сложениях и сдвигах
src/line_buffer.sv   строчный буфер на двухпортовой памяти
src/conv3x3.sv       свёртка 3x3 на двух строчных буферах
src/threshold.sv     порог
src/video_proc.sv    верхний уровень
tests/main.py        тесты тракта (с Python-моделью)
tests/picture.png    фотография для test_picture
tests/picture_out.png  результат её прогона через video_proc
docs/video_proc.pdf  подробный разбор RTL и тестов
lst/                 списки исходников и путей для cctb_bld
cctb_bld/            билд-система (git-сабмодуль)
```

Назначение каждого блока, каждого сигнала и каждой тестовой функции описано в
[docs/video_proc.pdf](docs/video_proc.pdf).

## Интерфейс

| Порт | Описание |
| --- | --- |
| `pixel_clk_i`, `hs_i`, `vs_i` | пиксельная частота и синхросигналы |
| `r_i`, `g_i`, `b_i` `[7:0]` | входной пиксель |
| `threshold_i [7:0]` | порог, действует сразу; должен быть синхронен `pixel_clk_i` |
| `pixel_clk_o` | та же пиксельная частота |
| `hs_o`, `vs_o` | входные HS/VS, задержанные на 8 тактов конвейера |
| `y_o` | бинарный пиксель: 1, если отклик свёртки больше порога |
| `valid_o` | 1 только для пикселей обрезанного кадра |

Среди входов нет data enable, поэтому активная область отсчитывается от
фронтов HS/VS по параметрам. По умолчанию это VGA 640×480@60:

| Параметр | По умолчанию | Описание |
| --- | --- | --- |
| `H_ACTIVE`, `V_ACTIVE` | 640, 480 | размер кадра |
| `H_SYNC`, `V_SYNC` | 96, 2 | длина синхроимпульса (в тактах, в строках) |
| `H_BP`, `V_BP` | 48, 33 | back porch (в тактах, в строках) |
| `HS_POL`, `VS_POL` | 0, 0 | активный уровень синхроимпульса |

Сброса среди входов тоже нет: до первого фронта VS `valid_o=0`.

## Как это работает

1. **Оттенки серого.** `Y = (77*R + 150*G + 29*B + 128) >> 8`, умножения
   разложены на сдвиги: `77 = 64+8+4+1`, `150 = 128+16+4+2`, `29 = 32-2-1`.
   На всех 2^24 цветах отличие от точной формулы меньше 1 градации.
2. **Свёртка.** Два буфера по `H_ACTIVE`×8 бит хранят две предыдущие строки,
   третья строка окна приходит со входа. Результат выдаётся, только когда всё
   окно внутри кадра, поэтому кадр обрезается на 1 пиксель с каждой стороны:
   640×480 → 638×478.
3. **Порог.** `y_o = (свёртка > threshold_i)`, сравнение знаковое:
   отрицательный отклик всегда даёт 0.

Окно с центром `(x-1, y-1)` собирается с приходом пикселя `(x, y)`, поэтому
относительно `hs_o`/`vs_o` картинка сдвинута на 1 пиксель вправо и вниз.

## Клонирование

```bash
git clone --recurse-submodules git@github.com:ilyakupriyan/video_proc.git
```

Если репозиторий уже склонирован без сабмодуля: `git submodule update --init`.
Сабмодуль `cctb_bld` лежит на `gitlab.borisblade.ru`, нужен доступ к нему.

## Запуск тестов (cctb_bld + Xcelium)

Команды выполняются из папки `cctb_bld`. При первом запуске cctb_bld сам
соберёт окружение с cocotb. Предупреждение `RDL not found` нормально: регистровой
модели в проекте нет.

```bash
cd cctb_bld

# все тесты
make run TOPLEVEL=video_proc

# один тест
make run TOPLEVEL=video_proc TESTCASE=test_flat_and_dot

# картинка с другим порогом (по умолчанию 64)
THRESHOLD=100 make run TOPLEVEL=video_proc TESTCASE=test_picture

# своя картинка: PNG 8 бит на канал без interlace, путь абсолютный
PICTURE=/path/to/my.png make run TOPLEVEL=video_proc TESTCASE=test_picture

# маленький кадр - намного быстрее
COMPILE_ARGS="-defparam video_proc.H_ACTIVE=64 -defparam video_proc.V_ACTIVE=48" \
    make run TOPLEVEL=video_proc

make simv        # вейвформы последнего прогона в SimVision
make clean_run   # удалить артефакты прогона
```

`COMPILE_ARGS` задаётся именно перед `make`, а не аргументом после него:
иначе Makefile cocotb не сможет дописать в эту переменную свои ключи.

## Список тестов

На каждом такте `hs_o`, `vs_o`, `valid_o` и `y_o` сравниваются с моделью,
поэтому проверяются и данные, и положение каждого пикселя. Тесты сами
подстраиваются под параметры, с которыми собран тракт.

| Тест | Что проверяет |
| --- | --- |
| `test_start_without_vsync` | до первого фронта VS `valid_o=0`; кадр после оборванного кадра обрабатывается верно |
| `test_grayscale` | оттенки серого отличаются от точной формулы меньше чем на 1 |
| `test_random_frames` | случайные кадры подряд, порог равен одному из откликов свёртки, два положения фронта VS |
| `test_threshold_control` | порог меняется с порта в каждой строке |
| `test_flat_and_dot` | однотонный кадр даёт нули, яркая точка - ровно одну единицу |
| `test_picture` | наглядный прогон: `tests/picture.png`, растянутая до размера кадра (`picture_in.png`) → контуры (`picture_out.png`) в папке запуска (для cctb_bld это `cctb_bld/tmp/run`, её удаляет `make clean_run`) |

`tests/picture.png` - фрагмент 640×480 фотографии `kodim20` из набора
[Kodak Lossless True Color Image Suite](https://r0k.us/graphics/kodak/). По
словам автора сайта, Kodak разрешила использовать эти снимки без ограничений.

Результат прогона через `video_proc` (640×480, порог 64) лежит в
`tests/picture_out.png`. Это пример для просмотра: тест его не читает и не
обновляет.

| Вход | Выход |
| --- | --- |
| ![Вход](tests/picture.png) | ![Контуры](tests/picture_out.png) |

## Локальный запуск без Xcelium (Icarus Verilog)

Нужен Icarus Verilog 12+ (`brew install icarus-verilog`). Из корня репозитория:

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install cocotb==1.9.2       # Python не новее 3.13

mkdir -p build && cd build
export PYTHONPATH=$PWD/../tests
SRCS=$(sed "s|^|$PWD/../|" ../lst/src.lst | tr '\n' ' ')
COCOTB_MK=$(cocotb-config --makefiles)/Makefile.sim

# маленький кадр, все тесты - несколько секунд
COMPILE_ARGS="-g2012 -Pvideo_proc.H_ACTIVE=64 -Pvideo_proc.V_ACTIVE=48" \
make -f $COCOTB_MK SIM=icarus TOPLEVEL_LANG=verilog VERILOG_SOURCES="$SRCS" \
    SIM_BUILD=sim_64x48 TOPLEVEL=video_proc MODULE=main

# полный кадр 640x480, все тесты - около двух минут
COMPILE_ARGS="-g2012" \
make -f $COCOTB_MK SIM=icarus TOPLEVEL_LANG=verilog VERILOG_SOURCES="$SRCS" \
    SIM_BUILD=sim_vga TOPLEVEL=video_proc MODULE=main
```

Для каждого набора параметров указывайте свой `SIM_BUILD`: при смене одних
только `COMPILE_ARGS` Makefile cocotb модель не пересобирает.

На свежих macOS `pip install cocotb==1.9.2` может упасть на линковке
(`unsupported mach-o filetype`). Тогда:

```bash
LDSHARED="clang -dynamiclib -undefined dynamic_lookup" \
LDCXXSHARED="clang++ -dynamiclib -undefined dynamic_lookup" \
pip install --no-cache-dir cocotb==1.9.2
```
