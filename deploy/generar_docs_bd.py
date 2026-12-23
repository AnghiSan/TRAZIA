# -*- coding: utf-8 -*-
"""
TRAZIA - genera la documentacion de la base de datos LEYENDO ORACLE (no se escribe a mano):
  docs/modelos/diccionario_datos.md   tablas, columnas, tipos, nulos, PK/FK/UK, CHECK, filas
  docs/modelos/modelo_fisico.md       diagramas E-R por dominio (con atributos, PK y FK), indices y tablespaces
  docs/plsql/catalogo_objetos.md      paquetes, procedimientos, funciones, triggers, vistas, jobs
  docs/seguridad/matriz_permisos.md   permisos de cada rol sobre cada objeto
Uso, desde la carpeta raiz, con TRAZIA instalado:   python deploy/generar_docs_bd.py
Lee la clave de SYSTEM de .env (no la escribe en ningun archivo).
"""
import os
from collections import defaultdict
from datetime import datetime

import oracledb

RAIZ = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
for linea in open(os.path.join(RAIZ, ".env"), encoding="utf-8"):
    linea = linea.strip()
    if linea and not linea.startswith("#") and "=" in linea:
        k, v = linea.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip())
DSN = os.environ.get("TRAZIA_TEST_DSN", "localhost:1521/FREEPDB1")
c = oracledb.connect(user="system", password=os.environ["ORACLE_PASSWORD"], dsn=DSN)
cur = c.cursor()
HOY = datetime.now().strftime("%d/%m/%Y %H:%M")
OW = "TRAZIA_OWNER"

DOMINIOS = {
    "1. Personas, huellas y vehiculos": ["PERSONA", "HUELLA_DIGITAL", "VEHICULO", "TIPO_VEHICULO",
                                         "PROPIEDAD_VEHICULO", "MUNICIPIO"],
    "2. Red de estaciones, combustible e inventario": ["ESTACION", "SURTIDOR", "COMBUSTIBLE", "RECEPCION_COMBUSTIBLE",
                                                       "SUBVENCION_COMBUSTIBLE", "FUNCIONARIO", "MUNICIPIO"],
    "3. Operacion, deteccion y desbloqueo": ["CARGA", "ALERTA", "REGLA_DETECCION", "TIPO_ALERTA",
                                             "SOLICITUD_DESBLOQUEO", "PERSONA", "VEHICULO", "SURTIDOR",
                                             "FUNCIONARIO", "HUELLA_DIGITAL", "SUBVENCION_COMBUSTIBLE"],
    "4. Auditoria de negocio": ["HISTORIAL", "FUNCIONARIO"],
}


def q(sql, **p):
    return cur.execute(sql, p).fetchall()


def cabecera(titulo, proposito):
    return [f"# {titulo}", "",
            "| Dato | Valor |", "|---|---|",
            f"| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |",
            f"| Version | 3.0 (generado automaticamente) |",
            f"| Fecha | {HOY} |",
            "| Responsables | Equipo TRAZIA (ver docs/README.md) |",
            f"| Fuente | Oracle, esquema {OW}, consultado con deploy/generar_docs_bd.py |",
            f"| Proposito | {proposito} |", "",
            "No editar a mano: vuelva a ejecutar el script despues de cambiar la base.", ""]


# ---------------------------------------------------------------- datos del catalogo
tablas = [r[0] for r in q("SELECT table_name FROM dba_tables WHERE owner=:o ORDER BY 1", o=OW)]
filas = {}
for t in tablas:
    filas[t] = cur.execute(f'SELECT COUNT(*) FROM {OW}."{t}"').fetchone()[0]
cols = defaultdict(list)
for t, col, tipo, largo, prec, esc, nulo, cid in q("""
        SELECT table_name, column_name, data_type, char_length, data_precision, data_scale, nullable, column_id
          FROM dba_tab_columns WHERE owner=:o ORDER BY table_name, column_id""", o=OW):
    if tipo in ("VARCHAR2", "CHAR"):
        tipo = f"{tipo}({largo})"
    elif tipo == "NUMBER" and prec:
        tipo = f"NUMBER({prec}{',' + str(esc) if esc else ''})"
    cols[t].append((col, tipo, nulo))
claves = defaultdict(lambda: defaultdict(set))
for t, col, tipo in q("""SELECT cc.table_name, cc.column_name, c.constraint_type FROM dba_cons_columns cc
                          JOIN dba_constraints c ON c.owner=cc.owner AND c.constraint_name=cc.constraint_name
                         WHERE cc.owner=:o AND c.constraint_type IN ('P','R','U')""", o=OW):
    claves[t][col].add({"P": "PK", "R": "FK", "U": "UK"}[tipo])
fks = q("""SELECT c.table_name, cc.column_name, r.table_name FROM dba_constraints c
             JOIN dba_cons_columns cc ON cc.owner=c.owner AND cc.constraint_name=c.constraint_name
             JOIN dba_constraints r ON r.owner=c.r_owner AND r.constraint_name=c.r_constraint_name
            WHERE c.owner=:o AND c.constraint_type='R' ORDER BY 1, 2""", o=OW)
checks = defaultdict(list)
for t, nombre, cond in q("""SELECT table_name, constraint_name, search_condition_vc FROM dba_constraints
                             WHERE owner=:o AND constraint_type='C' AND constraint_name NOT LIKE 'SYS\\_%' ESCAPE '\\'
                             ORDER BY 1, 2""", o=OW):
    checks[t].append((nombre, " ".join((cond or "").split())))
comentarios = {(t, col): com for t, col, com in q(
    "SELECT table_name, column_name, comments FROM dba_col_comments WHERE owner=:o AND comments IS NOT NULL", o=OW)}

# ---------------------------------------------------------------- diccionario
L = cabecera("TRAZIA - Diccionario de datos", "Describir cada tabla y columna tal como existe en Oracle.")
L += ["## Tablas y filas", "", f"Conteo al {HOY}. Las cargas incluyen las 5 que agregan las pruebas si ya se ejecutaron "
      "(ver evidence/conteos_canonicos.txt).", "", "| Tabla | Filas |", "|---|---:|"]
L += [f"| {t} | {filas[t]:,} |" for t in tablas] + [""]
for t in tablas:
    L += [f"### {t}", "", "| Columna | Tipo | Nulo | Claves | Comentario |", "|---|---|---|---|---|"]
    for col, tipo, nulo in cols[t]:
        L.append(f"| {col} | {tipo} | {'no' if nulo == 'N' else 'sí'} | {', '.join(sorted(claves[t][col]))} | "
                 f"{comentarios.get((t, col), '')} |")
    if checks[t]:
        L += ["", "Reglas CHECK:", ""] + [f"- `{n}`: `{cnd}`" for n, cnd in checks[t] if "IS NOT NULL" not in cnd]
    L.append("")
L += ["## Nota: HISTORIAL es polimorfico", "",
      "HISTORIAL.TABLA_AFECTADA + HISTORIAL.ID_REGISTRO apuntan a filas de distintas tablas (CARGA, ALERTA, PERSONA, "
      "VEHICULO, SOLICITUD_DESBLOQUEO, FUNCIONARIO, REGLA_DETECCION). Oracle no permite una FK hacia varias tablas, "
      "por eso no hay FK en esas columnas: la integridad la garantizan los triggers que escriben el historial, y "
      "tests/test_bd.py comprueba que ningun registro apunta a una fila inexistente.", ""]
os.makedirs(os.path.join(RAIZ, "docs", "modelos"), exist_ok=True)
open(os.path.join(RAIZ, "docs", "modelos", "diccionario_datos.md"), "w", encoding="utf-8").write("\n".join(L))

# ---------------------------------------------------------------- modelo fisico + E-R por dominio
L = cabecera("TRAZIA - Modelo fisico y diagramas E-R por dominio",
             "Mostrar las entidades con sus atributos, claves y relaciones reales, separadas por dominio.")
L += ["Notacion: `PK` clave primaria, `FK` clave foranea, `UK` unica. `||--o{` = uno a muchos.", ""]
for dom, ts in DOMINIOS.items():
    L += [f"## {dom}", "", "```mermaid", "erDiagram"]
    for t in ts:
        L.append(f"    {t} {{")
        for col, tipo, _ in cols[t]:
            k = claves[t][col]
            marca = " PK" if "PK" in k else (" FK" if "FK" in k else (" UK" if "UK" in k else ""))
            L.append(f"        {tipo.split('(')[0].replace(' ', '_')} {col}{marca}")
        L.append("    }")
    vistos = set()
    for hijo, col, padre in fks:
        if hijo in ts and padre in ts and (padre, hijo, col) not in vistos:
            vistos.add((padre, hijo, col))
            L.append(f'    {padre} ||--o{{ {hijo} : "{col.lower()}"')
    L += ["```", ""]
L += ["## Indices", "", "| Tabla | Indice | Columnas | Tipo | Tablespace |", "|---|---|---|---|---|"]
for t, i, cols_i, tipo, tbs in q("""
        SELECT i.table_name, i.index_name,
               LISTAGG(ic.column_name, ', ') WITHIN GROUP (ORDER BY ic.column_position), i.index_type, i.tablespace_name
          FROM dba_indexes i JOIN dba_ind_columns ic ON ic.index_owner=i.owner AND ic.index_name=i.index_name
         WHERE i.owner=:o AND i.index_name NOT LIKE 'SYS\\_%' ESCAPE '\\'
         GROUP BY i.table_name, i.index_name, i.index_type, i.tablespace_name ORDER BY 1, 2""", o=OW):
    L.append(f"| {t} | {i} | {cols_i} | {tipo} | {tbs} |")
L += ["", "## Tablespaces y espacio", "", "| Tablespace | Segmentos | MB usados |", "|---|---:|---:|"]
for tbs, n, mb in q("""SELECT tablespace_name, COUNT(*), ROUND(SUM(bytes)/1024/1024, 1) FROM dba_segments
                        WHERE owner=:o GROUP BY tablespace_name ORDER BY 1""", o=OW):
    L.append(f"| {tbs} | {n} | {mb} |")
L.append("")
open(os.path.join(RAIZ, "docs", "modelos", "modelo_fisico.md"), "w", encoding="utf-8").write("\n".join(L))

# ---------------------------------------------------------------- catalogo PL/SQL
L = cabecera("TRAZIA - Catalogo de objetos PL/SQL y vistas",
             "Listar cada objeto programado, su tipo, estado y quien puede ejecutarlo.")
eje = defaultdict(list)
for obj, rol, priv in q("SELECT table_name, grantee, privilege FROM dba_tab_privs WHERE owner=:o", o=OW):
    eje[obj].append(f"{rol} ({priv})")
for tipo in ("PACKAGE", "PROCEDURE", "FUNCTION", "TRIGGER", "VIEW", "MATERIALIZED VIEW"):
    objs = q("""SELECT object_name, status, TO_CHAR(last_ddl_time, 'DD/MM/YYYY') FROM dba_objects
                 WHERE owner=:o AND object_type=:t ORDER BY 1""", o=OW, t=tipo)
    if not objs:
        continue
    L += [f"## {tipo} ({len(objs)})", ""]
    if tipo == "TRIGGER":
        L += ["| Trigger | Tabla | Momento y evento | Estado |", "|---|---|---|---|"]
        info = {n: (tb, tt, ev) for n, tb, tt, ev in q(
            "SELECT trigger_name, table_name, trigger_type, triggering_event FROM dba_triggers WHERE owner=:o", o=OW)}
        for n, st, _ in objs:
            tb, tt, ev = info.get(n, ("", "", ""))
            L.append(f"| {n} | {tb} | {tt} {ev} | {st} |")
    else:
        L += ["| Objeto | Estado | Permisos | Ultimo cambio |", "|---|---|---|---|"]
        for n, st, f in objs:
            L.append(f"| {n} | {st} | {'; '.join(sorted(eje.get(n, []))) or 'solo el dueno'} | {f} |")
    if tipo == "PACKAGE":
        L += ["", "Subprogramas publicos de cada paquete:", ""]
        for pk, sub in q("""SELECT object_name, LISTAGG(DISTINCT procedure_name, ', ') WITHIN GROUP (ORDER BY procedure_name)
                             FROM dba_procedures WHERE owner=:o AND object_type='PACKAGE' AND procedure_name IS NOT NULL
                            GROUP BY object_name ORDER BY 1""", o=OW):
            L.append(f"- **{pk}**: {sub}")
    L.append("")
L += ["## Jobs del planificador", "", "| Job | Programacion | Estado |", "|---|---|---|"]
for n, rep, st in q("SELECT job_name, repeat_interval, state FROM dba_scheduler_jobs WHERE owner=:o", o=OW):
    L.append(f"| {n} | {rep} | {st} |")
L.append("")
os.makedirs(os.path.join(RAIZ, "docs", "plsql"), exist_ok=True)
open(os.path.join(RAIZ, "docs", "plsql", "catalogo_objetos.md"), "w", encoding="utf-8").write("\n".join(L))

# ---------------------------------------------------------------- matriz de permisos
roles = ["ROL_EMPLEADO", "ROL_ESTACION", "ROL_SUPERVISOR", "ROL_AUDITORIA", "ROL_DBA_TRAZIA", "TRAZIA_PORTAL"]
m = defaultdict(lambda: defaultdict(set))
for obj, rol, priv in q("SELECT table_name, grantee, privilege FROM dba_tab_privs WHERE owner=:o", o=OW):
    if rol in roles:
        m[obj][rol].add({"SELECT": "S", "INSERT": "I", "UPDATE": "U", "DELETE": "D", "EXECUTE": "X"}.get(priv, priv[:1]))
L = cabecera("TRAZIA - Matriz de permisos por rol (leida de Oracle)",
             "Mostrar el minimo privilegio real de cada rol sobre cada objeto.")
L += ["S = SELECT, I = INSERT, U = UPDATE (en columnas permitidas), D = DELETE, X = EXECUTE. Vacio = sin permiso.", "",
      "| Objeto | " + " | ".join(r.replace("ROL_", "") for r in roles) + " |", "|---|" + "---|" * len(roles)]
for obj in sorted(m):
    L.append(f"| {obj} | " + " | ".join("".join(sorted(m[obj][r])) for r in roles) + " |")
L += ["", "Permisos de sistema y vistas del diccionario:", ""]
for g, p in q("""SELECT grantee, LISTAGG(privilege, ', ') WITHIN GROUP (ORDER BY privilege) FROM dba_sys_privs
                  WHERE grantee LIKE 'ROL\\_%' ESCAPE '\\' OR grantee = 'TRAZIA_PORTAL' GROUP BY grantee ORDER BY 1"""):
    L.append(f"- **{g}** (sistema): {p}")
for g, p in q("""SELECT grantee, LISTAGG(table_name, ', ') WITHIN GROUP (ORDER BY table_name) FROM dba_tab_privs
                  WHERE owner='SYS' AND grantee LIKE 'ROL\\_%' ESCAPE '\\' GROUP BY grantee ORDER BY 1"""):
    L.append(f"- **{g}** (SELECT sobre vistas de SYS): {p}")
for g, p in q("""SELECT grantee, LISTAGG(granted_role, ', ') WITHIN GROUP (ORDER BY granted_role) FROM dba_role_privs
                  WHERE grantee LIKE 'ROL\\_%' ESCAPE '\\' GROUP BY grantee ORDER BY 1"""):
    L.append(f"- **{g}** (roles recibidos): {p}")
L.append("")
os.makedirs(os.path.join(RAIZ, "docs", "seguridad"), exist_ok=True)
open(os.path.join(RAIZ, "docs", "seguridad", "matriz_permisos.md"), "w", encoding="utf-8").write("\n".join(L))
print("Listo: docs/modelos/diccionario_datos.md, docs/modelos/modelo_fisico.md, "
      "docs/plsql/catalogo_objetos.md, docs/seguridad/matriz_permisos.md")
