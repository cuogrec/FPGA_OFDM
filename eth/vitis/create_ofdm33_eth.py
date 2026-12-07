# create_ofdm33_eth.py: tạo / cập nhật app component ofdm33_eth (M3: app OFDM + lwIP)
# trong workspace ofdm33_eth_ws, dùng lại platform zcu104_eth_plat của M1.
#
# Chạy bằng Python của Vitis 2024.2 (đóng Vitis IDE trước khi chạy):
#     C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s create_ofdm33_eth.py
# hoặc nháy đúp run_create_ofdm33_eth.bat cùng thư mục.
#
# Script làm:
#   1. BSP: xiltimer tick timer = psu_ttc_0 (mặc định None: XTimer_SetHandler không
#      làm gì, cờ timer của lwIP không bao giờ bật), build lại platform.
#   2. app ofdm33_eth từ template empty_application (bỏ qua nếu đã có).
#   3. chép nguồn từ repo sw/ vào ofdm33_eth/src (ghi đè: chạy lại script sau mỗi
#      lần sửa nguồn trong repo):
#        ofdm33_eth_app.c  net.c  net.h  uart_io.c  uart_io.h
#      (sw/ofdm33_app.c rev 3.7 KHÔNG chép: nó vẫn build riêng như cũ)
#   4. UserConfig.cmake: danh sách nguồn, thư viện lwip220 + m, -Wl,--wrap=outbyte, -O0
#      (giống bản build rev 3.7, để phép tính dấu phẩy động cho kết quả y hệt).
#   5. lscript.ld: stack 128 KB, heap 64 KB.
#   6. build app.
# Thong bao in ra viet khong dau (stdout cua Vitis tren Windows la cp1252).

import os
import re
import shutil
import sys
import vitis

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

WS = r"C:\Users\npcuo\Documents\ofdm33_eth_ws"
REPO_SW = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "sw"))
PLAT = "zcu104_eth_plat"
DOMAIN = "standalone_psu_cortexa53_0"
APP = "ofdm33_eth"
TEMPLATE = "empty_application"
SOURCES = ["ofdm33_eth_app.c", "net.c", "net.h", "uart_io.c", "uart_io.h"]
TICK_TIMER = "psu_ttc_0"
STACK = "0x20000"
HEAP = "0x10000"


def step(msg):
    print("\n========== " + msg + " ==========", flush=True)


def try_set(desc, fn):
    try:
        fn()
        print("  OK   " + desc, flush=True)
        return True
    except Exception as e:
        print("  LOI  " + desc + "  (" + str(e).strip().splitlines()[0] + ")", flush=True)
        return False


def cmake_set(text, key, values):
    """Thay khoi set(KEY ...) trong UserConfig.cmake bang gia tri moi."""
    body = "\n".join('"' + v + '"' for v in values)
    new = "set(" + key + "\n" + body + ("\n" if body else "") + ")"
    pat = re.compile(r"set\(" + re.escape(key) + r"\b[^)]*\)", re.S)
    if not pat.search(text):
        raise RuntimeError("khong thay set(" + key + ") trong UserConfig.cmake")
    return pat.sub(lambda m: new, text, count=1)


for f in SOURCES:
    if not os.path.isfile(os.path.join(REPO_SW, f)):
        sys.exit("Khong thay nguon: " + os.path.join(REPO_SW, f))

client = vitis.create_client()
try:
    client.set_workspace(path=WS)

    step("1. BSP: xiltimer tick timer = " + TICK_TIMER)
    platform = client.get_component(name=PLAT)
    domain = platform.get_domain(name=DOMAIN)
    try_set("XILTIMER_tick_timer = " + TICK_TIMER,
            lambda: domain.set_config(option="lib", param="XILTIMER_tick_timer",
                                      value=TICK_TIMER, lib_name="xiltimer"))
    print("  (khong duoc thi app tu chuyen sang nhip lwIP bang XTime, xem dong 'tick' trong lenh s)", flush=True)
    platform.build()

    step("2. App: " + APP)
    xpfm = os.path.join(WS, PLAT, "export", PLAT, PLAT + ".xpfm")
    if os.path.isdir(os.path.join(WS, APP)):
        print("  da co, dung lai", flush=True)
        app = client.get_component(name=APP)
    else:
        app = client.create_app_component(name=APP, platform=xpfm, domain=DOMAIN, template=TEMPLATE)
    src = os.path.join(WS, APP, "src")

    step("3. Chep nguon tu " + REPO_SW)
    for f in os.listdir(src):                       # bo file mau cua template (neu co)
        if f.endswith(".c") and f not in SOURCES:
            os.remove(os.path.join(src, f))
            print("  xoa " + f, flush=True)
    for f in SOURCES:
        shutil.copyfile(os.path.join(REPO_SW, f), os.path.join(src, f))
        print("  chep " + f, flush=True)

    step("4. UserConfig.cmake")
    ucfg = os.path.join(src, "UserConfig.cmake")
    with open(ucfg, "r", encoding="utf-8") as fh:
        t = fh.read()
    t = cmake_set(t, "USER_COMPILE_SOURCES", [f for f in SOURCES if f.endswith(".c")])
    t = cmake_set(t, "USER_LINK_LIBRARIES", ["lwip220", "m"])
    t = cmake_set(t, "USER_LINK_OTHER_FLAGS", ["-Wl,--wrap=outbyte"])
    t = re.sub(r"set\(USER_COMPILE_OPTIMIZATION_LEVEL [^)]*\)", "set(USER_COMPILE_OPTIMIZATION_LEVEL -O0)", t)
    with open(ucfg, "w", encoding="utf-8") as fh:
        fh.write(t)
    print("  OK   nguon, lwip220 + m, --wrap=outbyte, -O0", flush=True)

    step("5. lscript.ld: stack " + STACK + ", heap " + HEAP)
    ld = os.path.join(src, "lscript.ld")
    with open(ld, "r", encoding="utf-8") as fh:
        t = fh.read()
    t = re.sub(r"_STACK_SIZE = DEFINED\(_STACK_SIZE\) \? _STACK_SIZE : 0x[0-9A-Fa-f]+;",
               "_STACK_SIZE = DEFINED(_STACK_SIZE) ? _STACK_SIZE : " + STACK + ";", t)
    t = re.sub(r"_HEAP_SIZE = DEFINED\(_HEAP_SIZE\) \? _HEAP_SIZE : 0x[0-9A-Fa-f]+;",
               "_HEAP_SIZE = DEFINED(_HEAP_SIZE) ? _HEAP_SIZE : " + HEAP + ";", t)
    with open(ld, "w", encoding="utf-8") as fh:
        fh.write(t)
    print("  OK", flush=True)

    step("6. Build " + APP)
    app.build()
    elf = os.path.join(WS, APP, "build", APP + ".elf")
    print("  ELF: " + elf + ("  (OK)" if os.path.isfile(elf) else "  (KHONG THAY!)"), flush=True)

    step("XONG")
    print("Vitis IDE -> Open Workspace -> " + WS + " -> chon " + APP + " -> Run (JTAG).", flush=True)
    print("Tera Term 115200, PC: Ofdm33Monitor ket noi 192.168.1.10:5000.", flush=True)
finally:
    vitis.dispose()
