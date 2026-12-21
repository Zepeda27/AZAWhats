#!/usr/bin/env python3
# Corrige las dependencias de los tweaks inyectados en Frameworks/ para sideload:
# apunta su CydiaSubstrate a @loader_path (el framework está en la misma carpeta)
# y agrega un rpath @loader_path. Sin esto, los dylibs buscan CydiaSubstrate en
# rutas de jailbreak (.jbroot) que no existen y WhatsApp crashea al abrir.
import lief, sys, os, glob

app = sys.argv[1]
fw = os.path.join(app, "Frameworks")
RT = lief.MachO.LoadCommand.TYPE.RPATH

for dl in sorted(glob.glob(fw + "/*.dylib")):
    try:
        m = lief.MachO.parse(dl)
    except Exception as e:
        print("salto", os.path.basename(dl), e)
        continue
    changed = False
    for b in m:
        for lib in b.libraries:
            if "CydiaSubstrate" in lib.name and not lib.name.startswith("@loader_path"):
                lib.name = "@loader_path/CydiaSubstrate.framework/CydiaSubstrate"
                changed = True
        has_lp = any(c.command == RT and getattr(c, "path", "") == "@loader_path" for c in b.commands)
        if not has_lp:
            try:
                b.add(lief.MachO.RPathCommand.create("@loader_path"))
                changed = True
            except Exception as e:
                print("no pude agregar rpath:", e)
    if changed:
        m.write(dl)
        print("deps corregidas:", os.path.basename(dl))
    else:
        print("sin cambios:", os.path.basename(dl))
