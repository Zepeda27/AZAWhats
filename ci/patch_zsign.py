#!/usr/bin/env python3
# Parcha zsign para que, con UN solo perfil, también escriba embedded.mobileprovision
# dentro de CADA app extension (PlugIns/*.appex, Extensions/*.appex). Sin esto iOS
# mata la app al abrir (las extensiones quedan sin perfil). Es lo que hace AZASing.
import sys, os

p = sys.argv[1] if len(sys.argv) > 1 else "zsign/src/bundle.cpp"
src = open(p, "r", encoding="utf-8").read()

anchor = "\tif (m_pSignAssets) {"
block = (
    "\t\tif (!m_pSignAssets && m_pSignAsset && IsAppExtensionPath(strFolder) "
    "&& !m_pSignAsset->m_strProvData.empty()) {\n"
    "\t\t\tZFile::WriteFileV(m_pSignAsset->m_strProvData, "
    "\"%s/%s/embedded.mobileprovision\", m_strAppFolder.c_str(), strFolder.c_str());\n"
    "\t\t\tbForceSign = true;\n"
    "\t\t}\n"
)

if "IsAppExtensionPath(strFolder) && !m_pSignAsset->m_strProvData.empty()" in src:
    print("zsign ya estaba parchado")
    sys.exit(0)

if anchor not in src:
    print("ERROR: no encontré el ancla en bundle.cpp")
    sys.exit(1)

src = src.replace(anchor, block + anchor, 1)
open(p, "w", encoding="utf-8").write(src)
print("zsign parchado: perfil embebido en extensiones (modo 1 perfil)")
