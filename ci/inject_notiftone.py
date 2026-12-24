#!/usr/bin/env python3
# Inyecta AZANotifTone.dylib DENTRO de la extensión de notificaciones
# (ServiceExtension.appex, NSExtensionPointIdentifier com.apple.usernotifications.service).
# El dylib es auto-contenido (sin Substrate: solo runtime de ObjC + frameworks del
# sistema), así que basta copiarlo en Frameworks/ de la appex y agregar la orden de carga.
import lief, sys, os, glob, shutil, plistlib

app, dylib_src = sys.argv[1], sys.argv[2]

count = 0
for ext in sorted(glob.glob(app + "/PlugIns/*.appex")) + sorted(glob.glob(app + "/Extensions/*.appex")):
    ip = os.path.join(ext, "Info.plist")
    try:
        d = plistlib.load(open(ip, "rb"))
    except Exception:
        continue
    if d.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.usernotifications.service":
        continue
    exe = os.path.join(ext, d.get("CFBundleExecutable", ""))
    if not os.path.exists(exe):
        print("AVISO: no existe el ejecutable de", ext)
        continue

    efw = os.path.join(ext, "Frameworks")
    os.makedirs(efw, exist_ok=True)
    dst = os.path.join(efw, "AZANotifTone.dylib")
    shutil.copy(dylib_src, dst)

    mm = lief.MachO.parse(exe)
    for b in mm:
        already = any("AZANotifTone.dylib" in l.name for l in b.libraries)
        if not already:
            b.add_library("@executable_path/Frameworks/AZANotifTone.dylib")
    mm.write(exe)

    count += 1
    print("AZANotifTone inyectado DENTRO de:", ext)

print("extensiones de notificación modificadas:", count)
if count == 0:
    print("AVISO: no se encontró ServiceExtension (com.apple.usernotifications.service)")
