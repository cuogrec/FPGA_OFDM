# create_eth_ws.py: tạo workspace Vitis riêng cho M1 (lwIP Echo Server) trên ZCU104.
#
# Chạy bằng Python của Vitis 2024.2 (đóng Vitis IDE trước khi chạy):
#     C:\Xilinx\Vitis\2024.2\bin\vitis.bat -s create_eth_ws.py
# hoặc nháy đúp run_create_eth_ws.bat cùng thư mục.
#
# Script làm:
#   1. workspace  C:\Users\npcuo\Documents\ofdm33_eth_ws   (ngoài repo, không đụng workspace app OFDM)
#   2. platform   zcu104_eth_plat  từ XSA hiện tại (đã có GEM3 + MDIO3), standalone trên psu_cortexa53_0
#   3. thêm thư viện lwip220 vào BSP, tắt DHCP, bật interval timer cho xiltimer
#   4. build platform
#   5. app        echo_test  từ template lwIP Echo Server, build
# Chạy lại lần nữa vẫn được: thành phần nào đã có thì bỏ qua bước tạo.

import os
import sys
import vitis

# Thong bao trong script viet khong dau: stdout cua Vitis tren Windows la cp1252.
try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

WS = r"C:\Users\npcuo\Documents\ofdm33_eth_ws"
XSA = r"C:\Users\npcuo\Documents\ofdm33\vivado\ofdm33_rx\ofdm33_rx_bd_wrapper.xsa"
PLAT = "zcu104_eth_plat"
CPU = "psu_cortexa53_0"
DOMAIN = "standalone_psu_cortexa53_0"
APP = "echo_test"
TEMPLATE = "lwip_echo_server"


def step(msg):
    print("\n========== " + msg + " ==========", flush=True)


def try_set(desc, fn):
    """Bước cấu hình không bắt buộc: lỗi thì in cảnh báo rồi đi tiếp."""
    try:
        fn()
        print("  OK   " + desc, flush=True)
    except Exception as e:
        print("  BO QUA " + desc + "  (" + str(e).strip().splitlines()[0] + ")", flush=True)


if not os.path.isfile(XSA):
    sys.exit("Khong thay XSA: " + XSA)

client = vitis.create_client()
try:
    step("1. Workspace: " + WS)
    os.makedirs(WS, exist_ok=True)
    client.set_workspace(path=WS)

    step("2. Platform: " + PLAT)
    xpfm = os.path.join(WS, PLAT, "export", PLAT, PLAT + ".xpfm")
    if os.path.isdir(os.path.join(WS, PLAT)):
        print("  da co, dung lai", flush=True)
        platform = client.get_component(name=PLAT)
    else:
        platform = client.create_platform_component(
            name=PLAT, hw_design=XSA, os="standalone", cpu=CPU, domain_name=DOMAIN)

    step("3. BSP: lwip220, tat DHCP, interval timer")
    domain = platform.get_domain(name=DOMAIN)
    domain.set_lib(lib_name="lwip220")
    print("  OK   them lwip220", flush=True)
    try_set("lwip220_dhcp = false",
            lambda: domain.set_config(option="lib", param="lwip220_dhcp", value="false", lib_name="lwip220"))
    try_set("xiltimer: XILTIMER_en_interval_timer = true",
            lambda: domain.set_config(option="lib", param="XILTIMER_en_interval_timer", value="true", lib_name="xiltimer"))

    step("4. Build platform (vai phut)")
    platform.build()

    step("5. App: " + APP + " (template " + TEMPLATE + ")")
    if os.path.isdir(os.path.join(WS, APP)):
        print("  da co, dung lai", flush=True)
        app = client.get_component(name=APP)
    else:
        app = client.create_app_component(name=APP, platform=xpfm, domain=DOMAIN, template=TEMPLATE)
    app.build()

    step("XONG")
    print("Mo Vitis IDE -> File -> Open Workspace -> " + WS, flush=True)
    print("Chon " + APP + " trong khung Flow -> Run (bo o che do JTAG, mo Tera Term 115200).", flush=True)
finally:
    vitis.dispose()
