# mk_ws3.py -- workspace Vitis moi cho bitstream rev 4 (khong dong vao C:\vitis_ws2)
import os, re, vitis
WS  = "C:/vitis_ws3"
XSA = "C:/vitis_ws2/hw_rev4/ofdm33_rx_rev4.xsa"
SRC = "C:/Users/npcuo/Documents/ofdm33/sw"
PLAT, DOM, APP = "ofdm33_plat_r4", "standalone_psu_cortexa53_0", "ofdm33_app"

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
