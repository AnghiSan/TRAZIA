# -*- coding: utf-8 -*-
"""
Pruebas de la base de datos de TRAZIA (seguridad, reglas con bloqueo, portal, auditoria,
monitoreo y rendimiento antes/despues de un indice).
Uso, desde la carpeta del proyecto, con Oracle encendido y TRAZIA instalado:
    app/venv/bin/python tests/test_bd.py            (o cualquier python con oracledb)
Lee las claves del archivo .env. Escribe el resultado en evidence/pruebas_bd.txt
OJO: registra cargas de prueba "ahora" (quedan en la base como evidencia). Para que las
pruebas sean trazables, se anotan los conteos de cada tabla ANTES y DESPUES y la diferencia.
Conteo canonico de cargas: 66.931 tras una instalacion limpia (14 base + 66.917 generadas);
estas pruebas agregan 5, por eso despues de ellas hay 66.936.
"""
import os
import sys
import time
from datetime import datetime

import oracledb

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for linea in open(os.path.join(RAIZ, ".env"), encoding="utf-8"):
    linea = linea.strip()
    if linea and not linea.startswith("#") and "=" in linea:
        k, v = linea.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip())

DSN = os.environ.get("TRAZIA_TEST_DSN", "localhost:1521/FREEPDB1")
SYS_PWD = os.environ["ORACLE_PASSWORD"]
DEMO = os.environ["TRAZIA_DEMO_PWD"]
PORTAL_PWD = os.environ["TRAZIA_PORTAL_PWD"]
salida = []
fallas = 0


def log(txt=""):
    print(txt)
    salida.append(txt)


def ok(nombre, condicion, detalle=""):
    global fallas
    if not condicion:
        fallas += 1
    log(f"{'OK   ' if condicion else 'FALLA'} {nombre}{(' -> ' + str(detalle)) if detalle else ''}")


def con(usuario, clave):
    c = oracledb.connect(user=usuario, password=clave, dsn=DSN)
    c.cursor().execute("ALTER SESSION SET CURRENT_SCHEMA = TRAZIA_OWNER")
    return c


def error_de(f):
    """Ejecuta f() y devuelve el texto del error de Oracle (o None si no fallo)."""
    try:
        f()
        return None
    except oracledb.Error as e:
        return str(e).split("\n")[0]


def uno(c, sql, p=None):
    cur = c.cursor()
    cur.execute(sql, p or {})
    return cur.fetchone()


def registrar(c, tipo, placa, ci, huella, surtidor, litros, factura, bidones=None):
    cur = c.cursor()
    o_id, o_est, o_msg = cur.var(int), cur.var(str), cur.var(str)
    cur.callproc("pkg_operacion.registrar_carga",
                 [tipo, placa, ci, huella, surtidor, litros, factura, bidones, None, o_id, o_est, o_msg])
    c.commit()
    return o_id.getvalue(), o_est.getvalue(), o_msg.getvalue()


log(f"PRUEBAS DE BASE DE DATOS TRAZIA - {datetime.now():%d/%m/%Y %H:%M}  ({DSN})")
sysc = oracledb.connect(user="system", password=SYS_PWD, dsn=DSN)
sysc.cursor().execute("ALTER SESSION SET CURRENT_SCHEMA = TRAZIA_OWNER")



def conteos():
    cur = sysc.cursor()
    res = {}
    for (t,) in cur.execute("SELECT table_name FROM dba_tables WHERE owner = 'TRAZIA_OWNER' ORDER BY 1").fetchall():
        res[t] = uno(sysc, f'SELECT COUNT(*) FROM TRAZIA_OWNER."{t}"')[0]
    return res


ANTES = conteos()
log("\n== 0. Estado inicial (conteos antes de las pruebas) ==")
log("   " + ", ".join(f"{t.lower()}={n:,}" for t, n in ANTES.items()))

# ------------------------------------------------------------------ 1. datos
log("\n== 1. Datos cargados ==")
for t, minimo in (("persona", 1000), ("vehiculo", 1500), ("estacion", 20), ("carga", 50000)):
    n = uno(sysc, f"SELECT COUNT(*) FROM {t}")[0]
    ok(f"{t}: {n:,} filas (minimo {minimo:,})", n >= minimo)
meses = uno(sysc, "SELECT MONTHS_BETWEEN(MAX(CAST(fecha_hora AS DATE)), MIN(CAST(fecha_hora AS DATE))) FROM carga")[0]
ok(f"historia de {meses:.1f} meses", meses >= 5.9)
n = uno(sysc, "SELECT COUNT(*) FROM dba_objects WHERE owner='TRAZIA_OWNER' AND status <> 'VALID' AND object_type <> 'MATERIALIZED VIEW'")[0]
ok("todos los objetos del esquema VALIDOS (la vista materializada se refresca a pedido)", n == 0, n)

log("\n== 1b. Modelo corregido (auditoria critica) ==")
n = uno(sysc, "SELECT COUNT(*) FROM dba_tab_columns WHERE owner='TRAZIA_OWNER' AND table_name='FUNCIONARIO' AND column_name='CLAVE_HASH'")[0]
ok("FUNCIONARIO ya no tiene la columna obsoleta clave_hash (la clave es la de Oracle)", n == 0, n)
n = uno(sysc, "SELECT COUNT(*) FROM historial WHERE fecha_evento IS NULL")[0]
ok("HISTORIAL: todos los registros tienen fecha_evento", n == 0, n)
n = uno(sysc, "SELECT COUNT(*) FROM historial WHERE tabla_afectada = 'CARGA' AND fecha_evento < fecha_hora - INTERVAL '1' DAY")[0]
ok("HISTORIAL: los datos historicos guardan la fecha del evento (distinta de la fecha de auditoria)", n > 1000, f"{n:,} registros")
n = uno(sysc, """SELECT COUNT(*) FROM historial h WHERE tabla_afectada = 'CARGA' AND operacion = 'INSERT'
                  AND NOT EXISTS (SELECT 1 FROM carga c WHERE c.id_carga = h.id_registro AND h.fecha_evento = c.fecha_hora)""")[0]
ok("HISTORIAL: fecha_evento de cada alta de carga = fecha_hora de la carga", n == 0, n)
huerf = 0
for t, pk in (("CARGA", "id_carga"), ("ALERTA", "id_alerta"), ("PERSONA", "id_persona"), ("VEHICULO", "id_vehiculo"),
              ("SOLICITUD_DESBLOQUEO", "id_solicitud"), ("FUNCIONARIO", "id_funcionario"), ("REGLA_DETECCION", "id_regla")):
    huerf += uno(sysc, f"""SELECT COUNT(*) FROM historial h WHERE tabla_afectada = '{t}'
                           AND NOT EXISTS (SELECT 1 FROM {t} x WHERE x.{pk} = h.id_registro)""")[0]
ok("HISTORIAL polimorfico: ningun registro apunta a una fila que no existe", huerf == 0, huerf)
r = uno(sysc, """SELECT COUNT(*), SUM(CASE WHEN placa_cisterna IS NULL THEN 1 ELSE 0 END) FROM recepcion_combustible
                  WHERE tipo_registro IN ('SALDO_INICIAL', 'CONTEO_FISICO')""")
ok("RECEPCION: saldo inicial y conteo fisico sin placa de cisterna", r[0] > 0 and r[0] == r[1], r)
e = error_de(lambda: sysc.cursor().execute(
    """INSERT INTO recepcion_combustible (id_estacion, id_combustible, cantidad_litros, nro_guia, tipo_registro, placa_cisterna)
       VALUES ((SELECT MIN(id_estacion) FROM estacion), (SELECT MIN(id_combustible) FROM combustible), 10,
               'X-PRUEBA-CK', 'RECEPCION', NULL)"""))
ok("RECEPCION de cisterna sin placa: rechazada por ck_recepcion_cisterna", e and "CK_RECEPCION_CISTERNA" in e.upper(), e)
sysc.rollback()

# ------------------------------------------------------------------ 2. seguridad
log("\n== 2. Seguridad (minimo privilegio) ==")
emp = con("EMP_SOPOCACHI", DEMO)
e = error_de(lambda: emp.cursor().execute(
    "INSERT INTO carga (id_vehiculo,id_persona,id_surtidor,id_funcionario,cantidad_litros,metodo_verificacion,nro_factura,id_huella) "
    "VALUES (1,1,1,1,10,'HUELLA','X',1)"))
ok("EMPLEADO no puede insertar directo en CARGA", e and ("ORA-01031" in e or "ORA-41900" in e or "ORA-00942" in e), e)
e = error_de(lambda: emp.cursor().execute("UPDATE alerta SET estado='DESCARTADA'"))
ok("EMPLEADO no puede cambiar ALERTA", e is not None, e)
aud = con("AUDITOR1", DEMO)
e = error_de(lambda: aud.cursor().execute("SELECT ci FROM persona FETCH FIRST 1 ROWS ONLY"))
ok("AUDITORIA no ve la tabla PERSONA (datos personales)", e and "ORA-00942" in e, e)
r = uno(aud, "SELECT ci_enmascarado FROM vw_persona_enmascarada FETCH FIRST 1 ROWS ONLY")
ok("AUDITORIA ve el CI enmascarado", r and "****" in r[0], r)
n = uno(emp, "SELECT COUNT(*) FROM persona")[0]
ok("EMPLEADO lee PERSONA (lectura auditada por pol_trazia_lectura_sensible)", n > 0, n)
portal = con("TRAZIA_PORTAL", PORTAL_PWD)
e = error_de(lambda: portal.cursor().execute("SELECT * FROM carga FETCH FIRST 1 ROWS ONLY"))
ok("cuenta del PORTAL no lee tablas (solo pkg_portal)", e and "ORA-00942" in e, e)
e = error_de(lambda: oracledb.connect(user="TRAZIA_OWNER", password=os.environ["TRAZIA_OWNER_PWD"], dsn=DSN))
ok("cuenta duena TRAZIA_OWNER bloqueada", e and "ORA-28000" in e, e)
n = uno(sysc, "SELECT COUNT(*) FROM dba_role_privs WHERE grantee='SYSTEM' AND granted_role LIKE 'ROL\\_%' ESCAPE '\\'")[0]
ok("SYSTEM no tiene roles de TRAZIA", n == 0, n)
n = uno(sysc, "SELECT COUNT(*) FROM dba_roles WHERE role LIKE 'ROL\\_%' ESCAPE '\\'")[0]
ok("existen exactamente 5 roles ROL_*", n == 5, n)
n = uno(sysc, "SELECT COUNT(*) FROM dba_role_privs WHERE grantee='ROL_DBA_TRAZIA' AND granted_role='SELECT_CATALOG_ROLE'")[0]
ok("ROL_DBA_TRAZIA ya no tiene SELECT_CATALOG_ROLE (permisos puntuales)", n == 0, n)
n = uno(sysc, "SELECT COUNT(*) FROM dba_tab_privs WHERE grantee='ROL_DBA_TRAZIA' AND owner='SYS'")[0]
ok("ROL_DBA_TRAZIA tiene SELECT puntual sobre las vistas de monitoreo", n >= 14, n)
adm = con("ADMIN_BD", DEMO)
e = error_de(lambda: adm.cursor().callproc("pkg_admin.crear_personal",
                                            ["EMP_DEBIL", "clave123", 1, "EMPLEADO", 1, "X", "X"]))
ok("politica de claves: rechaza clave debil al crear personal", e and "ORA-20041" in e, e)
e = error_de(lambda: sysc.cursor().execute("UPDATE historial SET valor_nuevo = 'x' WHERE ROWNUM = 1"))
ok("HISTORIAL inmutable (ni SYSTEM puede modificarlo)", e and "ORA-20030" in e, e)
sup = con("SUP_SOPOCACHI", DEMO)
e = error_de(lambda: sup.cursor().execute("DELETE FROM historial WHERE ROWNUM = 1"))
ok("SUPERVISOR no puede borrar HISTORIAL", e is not None, e)
e = error_de(lambda: aud.cursor().execute("DELETE FROM audsys.aud$unified WHERE ROWNUM = 1"))
ok("AUDITORIA no puede borrar la auditoria de Oracle", e is not None, e)
r = uno(aud, "SELECT COUNT(*) FROM unified_audit_trail WHERE unified_audit_policies LIKE '%TRAZIA%'")
ok("AUDITORIA puede LEER la auditoria de Oracle", r is not None and r[0] >= 0, r)
for c in (emp, aud, portal, adm, sup):
    c.close()

# ------------------------------------------------------------------ 3. reglas y bloqueo
log("\n== 3. Motor de deteccion: cualquier alerta bloquea ==")
est = {r[0]: r[1:] for r in sysc.cursor().execute(
    "SELECT f.usuario, f.id_estacion, s.id_surtidor FROM funcionario f JOIN surtidor s ON s.id_estacion = f.id_estacion "
    "WHERE f.usuario IN ('EMP_CALACALA', 'EMP_CUARTOANILLO') AND s.id_combustible = 1")}
veh = uno(sysc, """
    SELECT v.placa, p.ci, v.capacidad_tanque FROM vehiculo v
      JOIN propiedad_vehiculo pv ON pv.id_vehiculo = v.id_vehiculo AND pv.fecha_fin IS NULL
      JOIN persona p ON p.id_persona = pv.id_persona
     WHERE v.estado = 'ACTIVO' AND p.estado = 'ACTIVO' AND v.id_combustible = 1 AND v.id_tipo_vehiculo = 1
       AND v.placa LIKE '%-T%'
       AND NOT EXISTS (SELECT 1 FROM carga c WHERE c.id_vehiculo = v.id_vehiculo AND c.fecha_hora > SYSTIMESTAMP - 3)
       AND NOT EXISTS (SELECT 1 FROM propiedad_vehiculo p2 WHERE p2.id_persona = p.id_persona AND p2.id_vehiculo <> v.id_vehiculo)
       AND NOT EXISTS (SELECT 1 FROM carga c WHERE c.id_persona = p.id_persona AND c.fecha_hora > SYSTIMESTAMP - 3)
     ORDER BY v.id_vehiculo FETCH FIRST 1 ROWS ONLY""")
placa, ci, tanque = veh
log(f"   vehiculo de prueba {placa} (tanque {tanque} L), conductor CI {ci}")
e1 = con("EMP_CALACALA", DEMO)
sur1 = est["EMP_CALACALA"][1]
e = error_de(lambda: registrar(e1, "VEHICULO", placa, ci, "HUELLA-0000000", sur1, 10, "T-HUELLA"))
ok("huella equivocada: carga rechazada", e and "ORA-20016" in e, e)
e = error_de(lambda: registrar(e1, "VEHICULO", placa, ci, f"HUELLA-{ci}", est["EMP_CUARTOANILLO"][1], 10, "T-OTRA"))
ok("empleado no registra en surtidor de otra estacion", e and "ORA-20002" in e, e)
idc, estado, msg = registrar(e1, "VEHICULO", placa, ci, f"HUELLA-{ci}", sur1, round(tanque * 0.3, 1), "T-0001")
ok("carga normal con huella: VALIDA", estado == "VALIDA", f"carga {idc} {estado}")
idc, estado, msg = registrar(e1, "VEHICULO", placa, ci, f"HUELLA-{ci}", sur1, round(tanque * 1.25, 1), "T-0002")
ok("carga mayor al tanque: BLOQUEADA", estado == "BLOQUEADA", f"carga {idc} {estado}: {msg}")
ok("  alerta RD-06 generada", msg and "RD-06" in msg, msg)
vest = uno(sysc, "SELECT estado FROM vehiculo WHERE placa = :p", {"p": placa})[0]
ok("  el vehiculo queda BLOQUEADO", vest == "BLOQUEADO", vest)
e = error_de(lambda: registrar(e1, "VEHICULO", placa, ci, f"HUELLA-{ci}", sur1, 5, "T-0003"))
ok("vehiculo bloqueado: siguiente carga rechazada", e and "ORA-20010" in e, e)

# portal: la persona pide el desbloqueo y el supervisor lo aprueba
portal = con("TRAZIA_PORTAL", PORTAL_PWD)
idp = portal.cursor().callfunc("pkg_portal.iniciar_sesion", int, [ci, "clave-incorrecta-1"])
ok("portal: clave incorrecta no entra", idp is None, idp)
portal.cursor().callproc("pkg_portal.activar_cuenta",
                         [ci, uno(sysc, "SELECT fecha_nacimiento FROM persona WHERE ci=:c", {"c": ci})[0],
                          uno(sysc, "SELECT telefono FROM persona WHERE ci=:c", {"c": ci})[0], "Prueba2026x", "S"])
portal.commit()
idp = portal.cursor().callfunc("pkg_portal.iniciar_sesion", int, [ci, "Prueba2026x"])
ok("portal: crear/recuperar cuenta con CI + nacimiento + celular y entrar", idp is not None, idp)
e = error_de(lambda: portal.cursor().callproc("pkg_portal.activar_cuenta",
                                              [ci, uno(sysc, "SELECT fecha_nacimiento FROM persona WHERE ci=:c", {"c": ci})[0],
                                               uno(sysc, "SELECT telefono FROM persona WHERE ci=:c", {"c": ci})[0],
                                               "Prueba2026x", "S", "texto-que-no-es-hash"]))
ok("portal: un hash con formato invalido es rechazado", e and "ORA-20064" in e, e)
email = uno(sysc, "SELECT email FROM persona WHERE ci=:c", {"c": ci})[0]
ok("portal: entra tambien con el correo", portal.cursor().callfunc("pkg_portal.iniciar_sesion", int, [email, "Prueba2026x"]) == idp)
e = error_de(lambda: portal.cursor().callproc("pkg_portal.activar_cuenta",
                                              [ci, datetime(1900, 1, 1), "70000000", "Prueba2026y", "S"]))
ok("portal: datos que no coinciden -> mensaje generico", e and "ORA-20060" in e, e)
ida = uno(sysc, "SELECT MIN(a.id_alerta) FROM alerta a WHERE a.id_carga = :c", {"c": idc})[0]
portal.cursor().callproc("pkg_portal.solicitar_desbloqueo", [idp, ida, "Me equivoque de cantidad en el surtidor, pido revisar."])
portal.commit()
ids = uno(sysc, "SELECT id_solicitud FROM solicitud_desbloqueo WHERE id_alerta = :a AND estado = 'PENDIENTE'", {"a": ida})[0]
ok("portal: solicitud de desbloqueo creada", ids is not None, ids)
sup = con("SUP_CALACALA", DEMO)
sup.cursor().callproc("pkg_supervision.resolver_solicitud", [ids, "S", "Revisado con la factura. Se desbloquea."])
sup.commit()
vest = uno(sysc, "SELECT estado FROM vehiculo WHERE placa = :p", {"p": placa})[0]
ok("supervisor aprueba: vehiculo ACTIVO de nuevo", vest == "ACTIVO", vest)
otro_sup = con("SUP_PLAN3000", DEMO)
e = error_de(lambda: otro_sup.cursor().callproc("pkg_supervision.revisar_alerta", [ida, "DESCARTADA", "x"]))
ok("supervisor de otra estacion no toca esa alerta", e and "ORA-20003" in e, e)

# RD-05 desplazamiento imposible: Cochabamba y enseguida Santa Cruz
e2 = con("EMP_CUARTOANILLO", DEMO)
time.sleep(1)
idc, estado, msg = registrar(e2, "VEHICULO", placa, ci, f"HUELLA-{ci}", est["EMP_CUARTOANILLO"][1], 5, "T-0004")
ok("Cochabamba -> Santa Cruz en segundos: BLOQUEADA por RD-05", estado == "BLOQUEADA" and "RD-05" in (msg or ""), msg)

# bidones RD-07: 40 L + 30 L en el mismo dia
per = uno(sysc, """SELECT p.ci FROM persona p WHERE p.estado = 'ACTIVO' AND p.ci LIKE '2%'
                    AND EXISTS (SELECT 1 FROM huella_digital h WHERE h.id_persona = p.id_persona AND h.estado='ACTIVA')
                    AND NOT EXISTS (SELECT 1 FROM carga c WHERE c.id_persona = p.id_persona AND c.fecha_hora > SYSTIMESTAMP - 2)
                    AND NOT EXISTS (SELECT 1 FROM funcionario f WHERE f.id_persona = p.id_persona)
                  ORDER BY p.id_persona DESC FETCH FIRST 1 ROWS ONLY""")[0]
_, est1, _ = registrar(e1, "BIDON", None, per, f"HUELLA-{per}", sur1, 40, "T-B001", 2)
_, est2, msg = registrar(e1, "BIDON", None, per, f"HUELLA-{per}", sur1, 30, "T-B002", 2)
pest = uno(sysc, "SELECT estado FROM persona WHERE ci = :c", {"c": per})[0]
ok("bidones 40 L + 30 L: segunda BLOQUEADA (RD-07) y persona BLOQUEADA",
   est1 == "VALIDA" and est2 == "BLOQUEADA" and pest == "BLOQUEADO", f"{est1}/{est2}/{pest} {msg}")
for c in (e1, e2, sup, otro_sup, portal):
    c.close()

# ------------------------------------------------------------------ 4. funciones analiticas
log("\n== 4. PL/SQL analitico ==")
c = con("ADMIN_BD", DEMO)
idv = uno(sysc, "SELECT id_vehiculo FROM vehiculo WHERE placa = :p", {"p": placa})[0]
r = uno(c, "SELECT fn_consumo_acumulado(:v, SYSDATE - 180), fn_diferencia_esperado_real(:v, 30) FROM dual", {"v": idv})
ok("fn_consumo_acumulado y fn_diferencia_esperado_real responden", r is not None, r)
r = uno(c, "SELECT fn_clasificar_alerta(MAX(id_alerta)) FROM alerta")
ok("fn_clasificar_alerta clasifica", r and r[0] in ("CRITICA", "ALTA", "MEDIA", "BAJA"), r)
cur = c.cursor()
rc = cur.var(oracledb.DB_TYPE_CURSOR)
cur.callproc("pr_reporte_estadistico", [datetime(2026, 1, 1), datetime.now(), rc])
filas = rc.getvalue().fetchall()
ok("pr_reporte_estadistico devuelve filas", len(filas) > 0, f"{len(filas)} filas")
rc = cur.var(oracledb.DB_TYPE_CURSOR)
cur.callproc("pr_analizar_historial", [90, 50, rc])
ok("pr_analizar_historial (desviacion >= 50%)", True, f"{len(rc.getvalue().fetchall())} vehiculos")
n = cur.var(int)
cur.callproc("pr_generar_alertas_exceso", [datetime.now(), n])
c.commit()
ok("pr_generar_alertas_exceso (RD-09) ejecuta", n.getvalue() is not None, f"{n.getvalue()} alertas nuevas")
for v in ("vw_consumo_propietario", "mv_consumo_diario_estacion") + tuple(
        f"vw_kpi{i:02d}_" for i in range(1, 13)):
    if v.endswith("_"):
        v = uno(sysc, "SELECT view_name FROM dba_views WHERE owner='TRAZIA_OWNER' AND LOWER(view_name) LIKE :v",
                {"v": v + "%"})[0]
    n = uno(c, f"SELECT COUNT(*) FROM {v}")[0]
    ok(f"{v.lower()} tiene datos", n > 0, n)
c.close()

# ------------------------------------------------------------------ 5. auditoria
log("\n== 5. Auditoria de Oracle (Unified Auditing) ==")
e = error_de(lambda: oracledb.connect(user="EMP_SOPOCACHI", password="ClaveMala_99xx", dsn=DSN))
ok("inicio de sesion con clave incorrecta es rechazado", e and "ORA-01017" in e, e)
time.sleep(2)
n = uno(sysc, "SELECT COUNT(DISTINCT policy_name) FROM audit_unified_enabled_policies WHERE policy_name LIKE 'POL\\_TRAZIA%' ESCAPE '\\'")[0]
ok("6 politicas de auditoria de TRAZIA activas", n == 6, n)
for pol, cond in (("POL_TRAZIA_SESIONES", "action_name = 'LOGON'"),
                  ("POL_TRAZIA_SESIONES", "action_name = 'LOGON' AND dbusername = 'TRAZIA_PORTAL'"),
                  ("POL_TRAZIA_LECTURA_SENSIBLE", "object_name = 'VW_PERSONA_ENMASCARADA' AND dbusername = 'AUDITOR1'"),
                  ("POL_TRAZIA_LECTURA_SENSIBLE", "object_name = 'PERSONA' AND action_name = 'SELECT'"),
                  ("POL_TRAZIA_SESIONES", "action_name = 'LOGOFF'"),
                  ("POL_TRAZIA_LOGON_FALLIDO", "return_code = 1017"),
                  ("POL_TRAZIA_DML_CRITICOS", "object_name = 'CARGA' AND action_name = 'INSERT'"),
                  ("POL_TRAZIA_DML_CRITICOS", "object_name = 'SOLICITUD_DESBLOQUEO'"),
                  ("POL_TRAZIA_ADMIN", "object_name = 'PKG_SUPERVISION'")):
    n = uno(sysc, f"""SELECT COUNT(*) FROM unified_audit_trail WHERE unified_audit_policies LIKE '%{pol}%' AND {cond}
                       AND event_timestamp > SYSTIMESTAMP - INTERVAL '1' HOUR""")[0]
    ok(f"{pol}: {cond}", n > 0, f"{n} registros")

# ------------------------------------------------------------------ 6. monitoreo
log("\n== 6. Monitoreo (como ADMIN_BD) ==")
c = con("ADMIN_BD", DEMO)
for nombre, sql in (("V$OSSTAT (CPU/RAM del servidor)", "SELECT COUNT(*) FROM v$osstat"),
                    ("V$SYSMETRIC", "SELECT COUNT(*) FROM v$sysmetric"),
                    ("V$SESSION", "SELECT COUNT(*) FROM v$session"),
                    ("DBA_TABLESPACE_USAGE_METRICS", "SELECT COUNT(*) FROM dba_tablespace_usage_metrics"),
                    ("V$SQLAREA (top SQL)", "SELECT COUNT(*) FROM v$sqlarea"),
                    ("V$SYSTEM_EVENT (esperas)", "SELECT COUNT(*) FROM v$system_event"),
                    ("V$CON_SYSMETRIC (metricas de la PDB)", "SELECT COUNT(*) FROM v$con_sysmetric"),
                    ("V$IOSTAT_FILE (I/O por tipo de archivo)", "SELECT COUNT(*) FROM v$iostat_file"),
                    ("V$RESOURCE_LIMIT (concurrencia)", "SELECT COUNT(*) FROM v$resource_limit"),
                    ("DBA_DATA_FILES (volumen)", "SELECT COUNT(*) FROM dba_data_files"),
                    ("V$LOG (redo)", "SELECT COUNT(*) FROM v$log")):
    e = error_de(lambda: uno(c, sql))
    ok(f"DBA lee {nombre}", e is None, e)
e = error_de(lambda: uno(c, "SELECT COUNT(*) FROM dba_users"))
ok("DBA de TRAZIA no lee otras vistas del diccionario (DBA_USERS): minimo privilegio", e is not None, e)
c.close()
c = con("SUP_SOPOCACHI", DEMO)
e = error_de(lambda: uno(c, "SELECT COUNT(*) FROM v$session"))
ok("SUPERVISOR no lee las vistas de monitoreo", e is not None, e)
c.close()

# ------------------------------------------------------------------ 7. rendimiento
log("\n== 7. Rendimiento: indice idx_carga_fecha (cargas por fecha) ==")
log("   Consulta medida (la pantalla de inicio la ejecuta en cada visita: cargas y litros de HOY en la red):")
SQL_P = ("SELECT COUNT(*), NVL(SUM(cantidad_litros), 0) FROM carga "
         "WHERE fecha_hora >= CAST(TRUNC(SYSDATE) - 1 AS TIMESTAMP)")
log("   " + SQL_P)
REPS = 200


def medir(etiqueta):
    cur = sysc.cursor()
    cur.execute(SQL_P).fetchone()
    t0 = time.perf_counter()
    for _ in range(REPS):
        cur.execute(SQL_P).fetchone()
    ms = (time.perf_counter() - t0) * 1000 / REPS
    sid = etiqueta.replace(" ", "_")[:30]
    sysc.cursor().execute(f"EXPLAIN PLAN SET STATEMENT_ID = '{sid}' FOR " + SQL_P)
    plan = [r[0] for r in sysc.cursor().execute(
        f"SELECT plan_table_output FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, '{sid}', 'BASIC +COST +ROWS'))")]
    log(f"   {etiqueta}: {ms:.3f} ms por consulta (promedio de {REPS})")
    for p in plan:
        if "|" in p:
            log("      " + p)
    return ms


n_cargas = uno(sysc, "SELECT COUNT(*) FROM carga")[0]
log(f"   tabla CARGA: {n_cargas:,} filas")
sysc.cursor().execute("DROP INDEX TRAZIA_OWNER.IDX_CARGA_FECHA")
antes = medir("SIN indice")
sysc.cursor().execute("CREATE INDEX TRAZIA_OWNER.IDX_CARGA_FECHA ON TRAZIA_OWNER.CARGA (fecha_hora) TABLESPACE TBS_TRAZIA_IDX")
sysc.cursor().execute("BEGIN DBMS_STATS.GATHER_TABLE_STATS('TRAZIA_OWNER', 'CARGA', cascade => TRUE); END;")
despues = medir("CON indice")
ok(f"con el indice la consulta es mas rapida ({antes:.3f} -> {despues:.3f} ms, {antes / despues:.1f} veces)", despues < antes)

log("\n   Vista materializada vs calculo directo (cargas y litros por estacion, 30 dias):")
SQL_D = """SELECT s.id_estacion, COUNT(*), SUM(c.cantidad_litros) FROM TRAZIA_OWNER.carga c
             JOIN TRAZIA_OWNER.surtidor s ON s.id_surtidor = c.id_surtidor
            WHERE c.fecha_hora >= SYSTIMESTAMP - INTERVAL '30' DAY GROUP BY s.id_estacion"""
SQL_M = """SELECT id_estacion, SUM(cargas), SUM(litros_validos) FROM TRAZIA_OWNER.mv_consumo_diario_estacion
            WHERE dia >= TRUNC(SYSDATE) - 30 GROUP BY id_estacion"""
for etiqueta, sql in (("directo sobre CARGA", SQL_D), ("vista materializada", SQL_M)):
    cur = sysc.cursor()
    cur.execute(sql).fetchall()
    t0 = time.perf_counter()
    for _ in range(30):
        cur.execute(sql).fetchall()
    log(f"   {etiqueta}: {(time.perf_counter() - t0) * 1000 / 30:.2f} ms por consulta")

DESPUES = conteos()
log("\n== 8. Estado final (lo que dejaron las pruebas) ==")
dif = {t: DESPUES[t] - ANTES.get(t, 0) for t in DESPUES if DESPUES[t] != ANTES.get(t, 0)}
log("   filas agregadas por las pruebas: " + (", ".join(f"{t.lower()} +{d}" for t, d in dif.items()) or "ninguna"))
log(f"   cargas: {ANTES.get('CARGA', 0):,} antes -> {DESPUES['CARGA']:,} despues")
sysc.close()
log(f"\nRESULTADO: {'TODAS LAS PRUEBAS OK' if fallas == 0 else str(fallas) + ' FALLA(S)'}")
os.makedirs(os.path.join(RAIZ, "evidence"), exist_ok=True)
with open(os.path.join(RAIZ, "evidence", "pruebas_bd.txt"), "w", encoding="utf-8") as f:
    f.write("\n".join(salida) + "\n")
sys.exit(1 if fallas else 0)
