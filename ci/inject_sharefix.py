#!/usr/bin/env python3
# Inyecta AZAShareFix.dylib en la(s) extension(es) de Compartir (appex) de WhatsApp,
# usando LIEF (cross-platform). Resuelve su dependencia de CydiaSubstrate al
# framework que cyan ya dejó en el app principal.
import lief, sys, os, glob, shutil, plistlib

app, sf_src = sys.argv[1], sys.argv[2]
fw = os.path.join(app, "Frameworks")
os.makedirs(fw, exist_ok=True)
sf_dst = os.path.join(fw, "AZAShareFix.dylib")
shutil.copy(sf_src, sf_dst)

# Buscar el substrate (ElleKit/CydiaSubstrate) que cyan puso en Frameworks
sub_rel = None
for p in sorted(glob.glob(fw + "/*")):
    n = os.path.basename(p).lower()
    if "substrate" in n or "ellekit" in n:
        if p.endswith(".framework"):
            inner = os.path.join(p, os.path.basename(p)[:-10])  # Nombre.framework/Nombre
            sub_rel = os.path.relpath(inner, fw)
        else:
            sub_rel = os.path.relpath(p, fw)
        break
print("substrate encontrado:", sub_rel)

# Reapuntar la dependencia de CydiaSubstrate del dylib -> @loader_path/<substrate>
m = lief.MachO.parse(sf_dst)
for b in m:
    for lib in b.libraries:
        if "Substrate" in lib.name and sub_rel:
            lib.name = "@loader_path/" + sub_rel
m.write(sf_dst)

# Agregar la orden de carga a cada appex de "share-services"
count = 0
for ext in sorted(glob.glob(app + "/PlugIns/*.appex")):
    ip = os.path.join(ext, "Info.plist")
    try:
        d = plistlib.load(open(ip, "rb"))
    except Exception:
        continue
    if d.get("NSExtension", {}).get("NSExtensionPointIdentifier") != "com.apple.share-services":
        continue
    exe = os.path.join(ext, d.get("CFBundleExecutable", ""))
    if not os.path.exists(exe):
        continue
    mm = lief.MachO.parse(exe)
    for b in mm:
        b.add_library("@executable_path/../../Frameworks/AZAShareFix.dylib")
    mm.write(exe)
    count += 1
    print("ShareFix inyectado en:", ext)

print("appex modificados:", count)
if count == 0:
    print("AVISO: no se encontró la extension de Compartir")
