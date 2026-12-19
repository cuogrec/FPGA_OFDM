# build_app_ws5.py -- copy sw/ofdm33_app.c vao C:\vitis_ws5\ofdm33_app\src va build lai ELF (app rev 4.0)
#   C:\Xilinx2\Vitis\2024.2\bin\vitis.bat -s docs\build_rev5\build_app_ws5.py
# Workspace tao lan dau bang mk_ws5.py. Khong dong vao C:\vitis_ws2, C:\vitis_ws3.
import os, shutil, sys, hashlib, vitis
WS  = "C:/vitis_ws5"
SRC = "C:/Users/npcuo/Documents/ofdm33/sw/ofdm33_app.c"
APP = "ofdm33_app"
if not os.path.isdir(os.path.join(WS, APP)):
    sys.exit("STOP: chua co %s/%s -- chay mk_ws5.py truoc" % (WS, APP))
dst = os.path.join(WS, APP, "src", "ofdm33_app.c")
shutil.copyfile(SRC, dst)
client = vitis.create_client()
client.set_workspace(path=WS)
app = client.get_component(name=APP)
app.build()
elf = os.path.join(WS, APP, "build", APP + ".elf")
ok = os.path.exists(elf)
print("ELF", elf, ok)
if ok:
    print("md5", hashlib.md5(open(elf, "rb").read()).hexdigest())
vitis.dispose()
