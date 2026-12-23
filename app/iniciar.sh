#!/bin/bash
# Inicia la web de TRAZIA sin Docker (lee la configuracion de ../.env). La primera vez instala lo necesario.
cd "$(dirname "$0")"
if [ ! -f ../.env ]; then echo "Falta el archivo .env: ejecute primero  bash deploy/instalar_bd.sh"; exit 1; fi
if [ ! -d venv ]; then
  echo "Preparando entorno de Python (solo la primera vez)..."
  python3 -m venv venv || { echo "Falta python3-venv. Ejecute: sudo apt install -y python3-venv"; exit 1; }
  ./venv/bin/pip install -r requirements.txt || exit 1
fi
./venv/bin/python app.py
