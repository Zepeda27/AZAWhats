#!/usr/bin/env python3
# Inyecta AZAShareFix.dylib DENTRO de la(s) extension(es) de Compartir (appex),
# de forma auto-contenida: copia el dylib y el substrate (ElleKit/CydiaSubstrate)
# dentro de la propia appex y resuelve la dependencia con @loader_path.
import lief, sys, os, glob, shutil, plistlib

app, sf_src = sys.argv[1], sys.argv[2]
main_fw = os.path.join(app, "Frameworks")

# Substrate que cyan dejó en el app principal
sub_fw = None
for p in sorted(glob.glob(main_fw + "/*")):
    n = os.path.basename(p).lower()
    if "substrate" in n or "ellekit" in n:
        sub_fw = p
        break
print("substrate del app principal:", sub_fw)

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

    efw = os.path.join(ext, "Frameworks")
    os.makedirs(efw, exist_ok=True)

    # 1) El dylib DENTRO de la appex
    sf_dst = os.path.join(efw, "AZAShareFix.dylib")
    shutil.copy(sf_src, sf_dst)

    # 2) Copiar el substrate DENTRO de la appex (auto-contenida)
    sub_rel = None
    if sub_fw:
        dst = os.path.join(efw, os.path.basename(sub_fw))
        if not os.path.exists(dst):
            if os.path.isdir(sub_fw):
                shutil.copytree(sub_fw, dst, symlinks=True)
            else:
                shutil.copy(sub_fw, dst)
        if sub_fw.endswith(".framework"):
            sub_rel = os.path.basename(sub_fw) + "/" + os.path.basename(sub_fw)[:-len(".framework")]
        else:
            sub_rel = os.path.basename(sub_fw)

    # 3) Reapuntar la dependencia de substrate del dylib -> @loader_path/<sub_rel>
    if sub_rel:
        m = lief.MachO.parse(sf_dst)
        for b in m:
            for lib in b.libraries:
                if "Substrate" in lib.name:
                    lib.name = "@loader_path/" + sub_rel
        m.write(sf_dst)

    # 4) Agregar la orden de carga al binario de la extension
    mm = lief.MachO.parse(exe)
    for b in mm:
        b.add_library("@executable_path/Frameworks/AZAShareFix.dylib")
    mm.write(exe)

    count += 1
    print("ShareFix inyectado DENTRO de:", ext)

print("appex modificados:", count)
if count == 0:
    print("AVISO: no se encontró la extension de Compartir")
