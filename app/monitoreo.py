# -*- coding: utf-8 -*-
"""
Monitoreo del servidor y de Oracle (pantalla del DBA).
Servidor de Oracle: CPU, RAM y carga los lee Oracle del sistema operativo donde corre (V$OSSTAT);
tasas de I/O y red del ultimo minuto (V$CON_SYSMETRIC); I/O acumulada por tipo de archivo
(V$IOSTAT_FILE); espacio de los archivos de Oracle, que viven en el volumen trazia_oradata
(DBA_DATA_FILES, DBA_TEMP_FILES, V$LOG).
Equipo de la web (contenedor trazia-app, NO el de Oracle): CPU, RAM, disco y red con psutil.
Oracle: instancia, sesiones (actuales, activas/inactivas y maximo desde el arranque, V$RESOURCE_LIMIT),
tablespaces, esperas y SQL mas costosos.
Es una FOTOGRAFIA en vivo: los valores "por segundo" son del ultimo intervalo de 60 s de Oracle;
los "acumulados" cuentan desde que arranco la instancia.
Minimo privilegio: ROL_DBA_TRAZIA tiene SELECT solo sobre estas vistas (01_seguridad.sql).
"""
from db import consultar, uno

try:
    import psutil
except ImportError:  # la pantalla funciona igual, sin los datos del equipo de la web
    psutil = None


def _metricas():
    """Metricas del ultimo minuto de la base conectada (en una PDB, V$CON_SYSMETRIC)."""
    _, filas = consultar("""SELECT metric_name, ROUND(MAX(value), 2) FROM v$con_sysmetric
                             WHERE metric_name IN ('Session Count', 'Average Active Sessions', 'Executions Per Sec',
                                   'User Transaction Per Sec', 'Physical Read Total Bytes Per Sec',
                                   'Physical Write Total Bytes Per Sec', 'Network Traffic Volume Per Sec',
                                   'Buffer Cache Hit Ratio', 'Database CPU Time Ratio', 'Logical Reads Per Sec',
                                   'Physical Reads Per Sec', 'Physical Writes Per Sec',
                                   'I/O Requests per Second', 'I/O Megabytes per Second')
                             GROUP BY metric_name""")
    return {n: v for n, v in filas}


def _cpu_servidor():
    """% de CPU del servidor de Oracle: dos lecturas de BUSY_TIME/IDLE_TIME (V$OSSTAT) a 1 segundo."""
    import time
    sql = "SELECT SUM(DECODE(stat_name,'BUSY_TIME',value)), SUM(DECODE(stat_name,'IDLE_TIME',value)) FROM v$osstat"
    b1, i1 = consultar(sql)[1][0]
    time.sleep(1)
    b2, i2 = consultar(sql)[1][0]
    total = (b2 - b1) + (i2 - i1)
    return 100.0 * (b2 - b1) / total if total else None


def leer():
    from datetime import datetime
    m = _metricas()
    ventana = uno("""SELECT TO_CHAR(MIN(begin_time), 'HH24:MI:SS') AS desde, TO_CHAR(MAX(end_time), 'HH24:MI:SS') AS hasta,
                            ROUND(MAX(intsize_csec) / 100) AS segundos
                       FROM v$con_sysmetric WHERE metric_name = 'Session Count'""")
    os_ = dict(consultar("""SELECT stat_name, value FROM v$osstat
                             WHERE stat_name IN ('NUM_CPUS','LOAD','PHYSICAL_MEMORY_BYTES','FREE_MEMORY_BYTES',
                                                 'INACTIVE_MEMORY_BYTES')""")[1])
    total = os_.get("PHYSICAL_MEMORY_BYTES") or 0
    libre = (os_.get("FREE_MEMORY_BYTES") or 0) + (os_.get("INACTIVE_MEMORY_BYTES") or 0)
    servidor = {
        "cpus": os_.get("NUM_CPUS"), "carga": os_.get("LOAD"),
        "cpu_pct": _cpu_servidor(),
        "ram_total_gb": total / 1024 ** 3 if total else None,
        "ram_pct": 100 * (total - libre) / total if total else None,
        "lect_mb": (m.get("Physical Read Total Bytes Per Sec") or 0) / 1024 ** 2,
        "escr_mb": (m.get("Physical Write Total Bytes Per Sec") or 0) / 1024 ** 2,
        "red_kb": (m.get("Network Traffic Volume Per Sec") or 0) / 1024,
    }
    servidor.update({"lect_ps": m.get("Physical Reads Per Sec"), "escr_ps": m.get("Physical Writes Per Sec"),
                     "io_req_ps": m.get("I/O Requests per Second"), "io_mb_ps": m.get("I/O Megabytes per Second")})
    # Espacio que ocupan los archivos de Oracle (volumen Docker trazia_oradata)
    volumen = uno("""SELECT ROUND((SELECT SUM(bytes) FROM dba_data_files) / 1024 / 1024 / 1024, 2) AS datos_gb,
                            ROUND((SELECT NVL(SUM(bytes), 0) FROM dba_temp_files) / 1024 / 1024 / 1024, 2) AS temp_gb,
                            ROUND((SELECT SUM(bytes * members) FROM v$log) / 1024 / 1024 / 1024, 2) AS redo_gb,
                            ROUND((SELECT SUM(GREATEST(bytes, maxbytes)) FROM dba_data_files) / 1024 / 1024 / 1024, 2) AS maximo_gb,
                            (SELECT COUNT(*) FROM dba_data_files) AS archivos
                       FROM dual""")
    io_archivos = consultar("""SELECT filetype_name AS tipo_archivo,
                                      SUM(small_read_reqs + large_read_reqs) AS lecturas,
                                      SUM(small_write_reqs + large_write_reqs) AS escrituras,
                                      SUM(small_read_megabytes + large_read_megabytes) AS mb_leidos,
                                      SUM(small_write_megabytes + large_write_megabytes) AS mb_escritos
                                 FROM v$iostat_file GROUP BY filetype_name
                               HAVING SUM(small_read_reqs + large_read_reqs + small_write_reqs + large_write_reqs) > 0
                                ORDER BY 4 DESC""")
    conc = uno("""SELECT current_utilization AS actuales, max_utilization AS maximo, limit_value AS limite
                    FROM v$resource_limit WHERE resource_name = 'sessions'""")
    est = uno("""SELECT SUM(CASE WHEN status = 'ACTIVE' THEN 1 ELSE 0 END) AS activas,
                        SUM(CASE WHEN status = 'INACTIVE' THEN 1 ELSE 0 END) AS inactivas
                   FROM v$session WHERE type = 'USER'""")
    equipo_web = None
    if psutil:
        disco = psutil.disk_usage("/")
        red = psutil.net_io_counters()
        equipo_web = {"cpu_pct": psutil.cpu_percent(interval=0.3), "ram_pct": psutil.virtual_memory().percent,
                      "disco_pct": disco.percent, "disco_libre_gb": disco.free / 1024 ** 3,
                      "red_env_mb": red.bytes_sent / 1024 ** 2, "red_rec_mb": red.bytes_recv / 1024 ** 2}
    instancia = uno("""SELECT i.instance_name, i.host_name, i.version_full AS version, i.status,
                              TO_CHAR(i.startup_time, 'DD/MM/YYYY HH24:MI') AS inicio,
                              ROUND(SYSDATE - i.startup_time, 1) AS dias_activa, d.name AS base, d.log_mode
                         FROM v$instance i CROSS JOIN v$database d""")
    sesiones = consultar("""SELECT NVL(username, '(procesos de Oracle)') AS usuario, status AS estado, COUNT(*) AS sesiones
                              FROM v$session GROUP BY username, status ORDER BY 3 DESC FETCH FIRST 15 ROWS ONLY""")
    tablespaces = consultar("""SELECT m.tablespace_name AS tablespace,
                                      ROUND(m.used_space * t.block_size / 1024 / 1024) AS usado_mb,
                                      ROUND(m.tablespace_size * t.block_size / 1024 / 1024) AS maximo_mb,
                                      ROUND(m.used_percent, 1) AS pct_usado
                                 FROM dba_tablespace_usage_metrics m JOIN dba_tablespaces t ON t.tablespace_name = m.tablespace_name
                                ORDER BY m.used_percent DESC""")
    esperas = consultar("""SELECT event AS evento, wait_class AS clase, total_waits AS esperas,
                                  ROUND(time_waited_micro / 1e6, 1) AS segundos
                             FROM v$system_event WHERE wait_class <> 'Idle'
                            ORDER BY time_waited_micro DESC FETCH FIRST 10 ROWS ONLY""")
    top_sql = consultar("""SELECT sql_id, executions AS ejecuciones, ROUND(elapsed_time / 1e6, 2) AS seg_total,
                                  ROUND(elapsed_time / NULLIF(executions, 0) / 1e3, 2) AS ms_por_ejec,
                                  ROUND(cpu_time / 1e6, 2) AS seg_cpu,
                                  buffer_gets AS lecturas_logicas, disk_reads AS lecturas_disco,
                                  first_load_time AS en_memoria_desde,
                                  SUBSTR(sql_text, 1, 80) AS sql
                             FROM v$sqlarea WHERE parsing_schema_name NOT IN ('SYS', 'SYSTEM')
                            ORDER BY elapsed_time DESC FETCH FIRST 10 ROWS ONLY""")
    top_sql_prom = consultar("""SELECT sql_id, executions AS ejecuciones,
                                       ROUND(elapsed_time / NULLIF(executions, 0) / 1e3, 2) AS ms_por_ejec,
                                       ROUND(buffer_gets / NULLIF(executions, 0)) AS lect_logicas_por_ejec,
                                       SUBSTR(sql_text, 1, 80) AS sql
                                  FROM v$sqlarea WHERE parsing_schema_name NOT IN ('SYS', 'SYSTEM') AND executions >= 5
                                 ORDER BY elapsed_time / NULLIF(executions, 0) DESC NULLS LAST FETCH FIRST 10 ROWS ONLY""")
    io_ = consultar("""SELECT name AS estadistica, value AS valor FROM v$sysstat
                        WHERE name IN ('physical reads', 'physical writes', 'session logical reads',
                                       'user commits', 'execute count', 'parse count (hard)')
                        ORDER BY name""")
    from db import sesiones_abiertas
    return {"muestra": datetime.now().strftime("%d/%m/%Y %H:%M:%S"), "ventana": ventana, "volumen": volumen,
            "io_archivos": io_archivos, "conc": conc, "est": est, "top_sql_prom": top_sql_prom,
            "pools_web": sesiones_abiertas(), "m": m, "servidor": servidor, "equipo_web": equipo_web, "instancia": instancia, "sesiones": sesiones,
            "tablespaces": tablespaces, "esperas": esperas, "top_sql": top_sql, "io": io_}
