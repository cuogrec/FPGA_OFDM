# mk_ws5.py -- workspace Vitis moi cho bitstream rev 5 (khong dong vao C:\vitis_ws2, C:\vitis_ws3)
#   C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s docs\build_rev5\mk_ws5.py
# App: sw/ofdm33_app.c hien tai (rev 4.0: soft mac dinh bat khi PL co soft_en; xem docs/TEST_SOFT.md).
import os, re, sys, vitis
WS  = "C:/vitis_ws5"
XSA = "C:/Users/npcuo/Documents/ofdm33/build_soft/ofdm33_rx_rev5.xsa"
SRC = "C:/Users/npcuo/Documents/ofdm33/sw"
PLAT, DOM, APP = "ofdm33_plat_r5", "standalone_psu_cortexa53_0", "ofdm33_app"
if os.path.exists(WS):
    sys.exit("STOP: %s da ton tai -- khong ghi de" % WS)

client = vitis.create_client()
client.set_workspace(path=WS)
plat = client.create_platform_component(name=PLAT, hw_design=XSA, os="standalone",
                                        cpu="psu_cortexa53_0", domain_name=DOM)
plat.build()
xpfm = os.path.join(WS, PLAT, "export", PLAT, PLAT + ".xpfm")
print("XPFM", xpfm, os.path.exists(xpfm))
app = client.create_app_component(name=APP, platform=xpfm, domain=DOM, template="empty_application")
app.import_files(from_loc=SRC, files=["ofdm33_app.c"], dest_dir_in_cmp="src")
uc = os.path.join(WS, APP, "src", "UserConfig.cmake")
s = open(uc).read()
s = re.sub(r"set\(USER_LINK_LIBRARIES\s*\n\)", "set(USER_LINK_LIBRARIES\nm\n)", s)
s = re.sub(r"set\(USER_LINK_OTHER_FLAGS\s*\n\)", "set(USER_LINK_OTHER_FLAGS\n-u _printf_float\n)", s)
open(uc, "w").write(s)
print("USERCFG m:", "USER_LINK_LIBRARIES\nm\n" in s, "printf_float:", "-u _printf_float" in s)
app.build()
elf = os.path.join(WS, APP, "build", APP + ".elf")
print("ELF", elf, os.path.exists(elf))
vitis.dispose()
