#!/usr/bin/env python3
"""Sube el CFBundleVersion del app principal y de TODAS sus extensiones/bundles
(.app y .appex, a cualquier nivel: PlugIns, Extensions, Watch, etc.) al MISMO
valor: {version_original}.{run}.

iOS exige que el app y sus extensiones tengan exactamente la misma versión; si no
coinciden, cancela la instalación de la actualización por OTA. Subimos la versión
interna por cada build (pegándole el run_number) para que cada OTA sea más nueva y
iOS la reemplace, manteniendo todos los bundles iguales.

Uso: bump_version.py <ruta_del_.app> <run_number>
"""
import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
run = sys.argv[2]

# Versión base = la del app principal (el .app recién extraído del IPA original).
with open(app / "Info.plist", "rb") as f:
    d0 = plistlib.load(f)
base = d0.get("CFBundleVersion") or d0.get("CFBundleShortVersionString") or "1"
# iOS no siempre reconoce "1141576722.177" como más nuevo que "1141576722" (no toma
# en cuenta el componente pegado al final). Si la versión base es un entero puro, le
# SUMAMOS el run para subir el número en sí; si no, caemos a agregar ".run".
if base.isdigit():
    newver = str(int(base) + int(run))
else:
    newver = f"{base}.{run}"

count = 0
for info in app.rglob("Info.plist"):
    # Solo los Info.plist que son raíz de un bundle (.app o .appex); los de
    # frameworks u otros recursos no deben coincidir con el app y no se tocan.
    if not (info.parent.name.endswith(".app") or info.parent.name.endswith(".appex")):
        continue
    try:
        with open(info, "rb") as f:
            d = plistlib.load(f)
    except Exception:  # noqa: BLE001
        continue
    if "CFBundleVersion" not in d:
        continue
    d["CFBundleVersion"] = newver
    with open(info, "wb") as f:
        plistlib.dump(d, f, fmt=plistlib.FMT_BINARY)
    count += 1
    print(f"  {info.parent.name} -> {newver}")

print(f"CFBundleVersion -> {newver} en {count} bundles")
