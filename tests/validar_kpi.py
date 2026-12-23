# -*- coding: utf-8 -*-
"""
TRAZIA - valida los 12 KPI: compara lo que muestra cada vista vw_kpiNN con un calculo
INDEPENDIENTE hecho directamente sobre las tablas base. Si no coinciden, el KPI esta mal.
Uso, desde la carpeta raiz:   python tests/validar_kpi.py
Escribe evidence/validacion_kpi.txt (valor de la vista, valor de control, diferencia, OK/FALLA).
Primero refresca la vista materializada (los KPI 04, 05 y 06 la usan).
"""
import os
import sys
from datetime import datetime

import oracledb

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for linea in open(os.path.join(RAIZ, ".env"), encoding="utf-8"):
    linea = linea.strip()
    if linea and not linea.startswith("#") and "=" in linea:
        k, v = linea.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip())
c = oracledb.connect(user="system", password=os.environ["ORACLE_PASSWORD"],
                     dsn=os.environ.get("TRAZIA_TEST_DSN", "localhost:1521/FREEPDB1"))
cur = c.cursor()
cur.execute("ALTER SESSION SET CURRENT_SCHEMA = TRAZIA_OWNER")
cur.execute("BEGIN DBMS_MVIEW.REFRESH('TRAZIA_OWNER.MV_CONSUMO_DIARIO_ESTACION', 'C'); END;")

# (KPI, que se compara, SQL de la vista, SQL de control sobre tablas base, tolerancia)
CASOS = [
    ("K01", "litros reales de 30 dias (vehiculos)",
     "SELECT SUM(litros_reales) FROM vw_kpi01_esperado_real",
     """SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND id_vehiculo IS NOT NULL
         AND fecha_hora >= CAST(TRUNC(SYSDATE) - 30 AS TIMESTAMP)""", 4),
    ("K02", "vehiculos con cargas",
     "SELECT SUM(vehiculos_con_cargas) FROM vw_kpi02_doble_tanque",
     "SELECT COUNT(DISTINCT id_vehiculo) FROM carga WHERE tipo_despacho = 'VEHICULO' AND estado IN ('VALIDA', 'BLOQUEADA')", 0),
    ("K03", "vehiculos con cargas validas",
     "SELECT SUM(vehiculos) FROM vw_kpi03_consumo_cilindrada",
     "SELECT COUNT(DISTINCT id_vehiculo) FROM carga WHERE estado = 'VALIDA' AND id_vehiculo IS NOT NULL", 0),
    ("K04", "litros ingresados (saldo inicial + recepciones)",
     "SELECT SUM(litros_ingresados) FROM vw_kpi04_balance_volumetrico",
     "SELECT SUM(cantidad_litros) FROM recepcion_combustible WHERE tipo_registro IN ('SALDO_INICIAL', 'RECEPCION')", 0),
    ("K04", "litros despachados (cargas validas)",
     "SELECT SUM(litros_despachados) FROM vw_kpi04_balance_volumetrico",
     "SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA'", 1),
    ("K05", "litros validos de 30 dias en la red",
     "SELECT SUM(litros_30d) FROM vw_kpi05_rendimiento_estacion",
     "SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND fecha_hora >= CAST(TRUNC(SYSDATE) - 30 AS TIMESTAMP)", 20),
    ("K06", "despacho de 14 dias (promedio x 14)",
     "SELECT SUM(despacho_promedio_dia) * 14 FROM vw_kpi06_autonomia",
     "SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND fecha_hora >= CAST(TRUNC(SYSDATE) - 14 AS TIMESTAMP)", 7 * 60),
    ("K07", "pares vehiculo-semana activos",
     "SELECT SUM(vehiculos_activos) FROM vw_kpi07_carga_cruzada",
     """SELECT COUNT(*) FROM (SELECT DISTINCT id_vehiculo, TRUNC(CAST(fecha_hora AS DATE), 'IW') FROM carga
                               WHERE tipo_despacho = 'VEHICULO')""", 0),
    ("K08", "suma de porcentajes (debe ser 100)",
     "SELECT SUM(pct_litros) FROM vw_kpi08_concentracion", "SELECT 100 FROM dual", 0.05),
    ("K09", "solicitudes de desbloqueo",
     "SELECT SUM(solicitudes) FROM vw_kpi09_atencion_solicitudes", "SELECT COUNT(*) FROM solicitud_desbloqueo", 0),
    ("K10", "alertas por regla",
     "SELECT SUM(alertas) FROM vw_kpi10_anomalias_regla", "SELECT COUNT(*) FROM alerta", 0),
    ("K11", "cargas por hora y dia",
     "SELECT SUM(cargas) FROM vw_kpi11_horario", "SELECT COUNT(*) FROM carga", 0),
    ("K12", "alertas pendientes",
     "SELECT SUM(alertas) FROM vw_kpi12_gestion_alertas WHERE estado = 'PENDIENTE'",
     "SELECT COUNT(*) FROM alerta WHERE estado = 'PENDIENTE'", 0),
]

salida = [f"VALIDACION DE LOS 12 KPI - {datetime.now():%d/%m/%Y %H:%M}",
          "Cada fila compara la vista del KPI con un calculo independiente sobre las tablas base.",
          "La tolerancia solo cubre el redondeo que hace la vista.", "",
          f"{'KPI':4} {'Comparacion':46} {'Vista':>14} {'Control':>14} {'Dif.':>8}  Resultado"]
fallas = 0
for kpi, que, sv, sc, tol in CASOS:
    v = cur.execute(sv).fetchone()[0] or 0
    k = cur.execute(sc).fetchone()[0] or 0
    dif = float(v) - float(k)
    ok = abs(dif) <= tol
    fallas += 0 if ok else 1
    salida.append(f"{kpi:4} {que:46} {float(v):>14,.2f} {float(k):>14,.2f} {dif:>8.2f}  {'OK' if ok else 'FALLA'}")
salida += ["", f"RESULTADO: {'LOS 12 KPI COINCIDEN CON LAS TABLAS BASE' if fallas == 0 else str(fallas) + ' FALLA(S)'}"]
print("\n".join(salida))
os.makedirs(os.path.join(RAIZ, "evidence"), exist_ok=True)
open(os.path.join(RAIZ, "evidence", "validacion_kpi.txt"), "w", encoding="utf-8").write("\n".join(salida) + "\n")
sys.exit(1 if fallas else 0)
