# Cómo contribuir a TRAZIA

1. **Una rama por cambio**: `git checkout -b area/descripcion` (por ejemplo `bd/indice-alertas`).
2. **Nunca** suba `.env`, `backups/`, archivos `.dmp` ni datos reales de personas. Use solo datos ficticios.
3. Antes del pull request, con TRAZIA instalado:
   ```
   bash deploy/instalar_bd.sh
   docker compose up -d --build app
   python tests/test_bd.py
   python tests/test_web.py
   python tests/validar_kpi.py
   ```
   Todas deben terminar en «OK». Si cambió tablas, vistas o paquetes: `python deploy/generar_docs_bd.py`.
4. Anote el cambio en `CHANGELOG.md` (sección de la próxima versión).
5. Abra el pull request en GitHub; **otro integrante** lo revisa y lo aprueba antes del merge.
6. Scripts SQL: deben poder ejecutarse en una instalación limpia y detenerse con error si algo falla
   (`WHENEVER SQLERROR EXIT FAILURE`). No use `|| true` ni mensajes de «AVISO» para ocultar errores.
7. Documentos: cada uno lleva versión, fecha, responsable e historial de cambios.
