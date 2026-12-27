#!/usr/bin/env python3
# Inyecta AZAWidget.dylib en la APP principal y en el WidgetExtension.appex
# (NSExtensionPointIdentifier com.apple.widgetkit-extension), para redirigir
# los App Groups de WhatsApp a los del perfil. Ambos corren el mismo mapeo y
# comparten el casillero válido. El dylib es auto-contenido (sin Substrate).
import lief, sys, os, glob, shutil, plistlib

app, dylib_src = sys.argv[1], sys.argv[2]


def inject(exe_dir, exe_name, label):
    exe = os.path.join(exe_dir, exe_name)
    if not exe_name or not os.path.exists(exe):
        print("AVISO: no existe el ejecutable de", label, "->", exe)
        return False
    fw = os.path.join(exe_dir, "Frameworks")
    os.makedirs(fw, exist_ok=True)
    shutil.copy(dylib_src, os.path.join(fw, "AZAWidget.dylib"))
    mm = lief.MachO.parse(exe)
    for b in mm:
        if not any("AZAWidget.dylib" in l.name for l in b.libraries):
            b.add_library("@executable_path/Frameworks/AZAWidget.dylib")
    mm.write(exe)
    print("AZAWidget inyectado en", label, ":", exe)
    return True


# 1) App principal
try:
    appd = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
    inject(app, appd.get("CFBundleExecutable", ""), "APP")
except Exception as e:
    print("AVISO: no pude leer Info.plist de la app:", e)

# 2) WidgetExtension
count = 0
for ext in sorted(glob.glob(app + "/PlugIns/*.appex")) + sorted(glob.glob(app + "/Extensions/*.appex")):
    try:
        d = plistlib.load(open(os.path.join(ext, "Info.plist"), "rb"))
    except Exception:
        continue
    if d.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.widgetkit-extension":
        continue
    if inject(ext, d.get("CFBundleExecutable", ""), "WIDGET"):
        count += 1

print("widgets modificados:", count)
if count == 0:
    print("AVISO: no se encontró WidgetExtension (com.apple.widgetkit-extension)")
