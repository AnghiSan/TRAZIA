# TRAZIA - Matriz de permisos por rol (leida de Oracle)

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Version | 3.0 (generado automaticamente) |
| Fecha | 21/12/2026 23:50 |
| Responsables | Equipo TRAZIA (ver docs/README.md) |
| Fuente | Oracle, esquema TRAZIA_OWNER, consultado con deploy/generar_docs_bd.py |
| Proposito | Mostrar el minimo privilegio real de cada rol sobre cada objeto. |

No editar a mano: vuelva a ejecutar el script despues de cambiar la base.

S = SELECT, I = INSERT, U = UPDATE (en columnas permitidas), D = DELETE, X = EXECUTE. Vacio = sin permiso.

| Objeto | EMPLEADO | ESTACION | SUPERVISOR | AUDITORIA | DBA_TRAZIA | TRAZIA_PORTAL |
|---|---|---|---|---|---|---|
| ALERTA | S | S | S | S | S |  |
| CARGA | S | S | S | S | S |  |
| COMBUSTIBLE | S | S | S | S | ISU |  |
| ESTACION | S | S | S | S | ISU |  |
| FN_CLASIFICAR_ALERTA |  |  | X | X | X |  |
| FN_CONSUMO_ACUMULADO |  |  | X | X | X |  |
| FN_CONSUMO_ESPERADO |  |  | X | X | X |  |
| FN_DIFERENCIA_ESPERADO_REAL |  |  | X | X | X |  |
| FUNCIONARIO |  |  | S | S | S |  |
| HISTORIAL |  |  | S | S | S |  |
| HUELLA_DIGITAL | S | S | S |  | S |  |
| MUNICIPIO | S | S | S | S | ISU |  |
| MV_CONSUMO_DIARIO_ESTACION |  |  | S | S | S |  |
| PERSONA | S | IS | IS |  | IS |  |
| PKG_ADMIN |  |  |  |  | X |  |
| PKG_OPERACION | X |  | X |  | X |  |
| PKG_PORTAL |  |  |  |  |  | X |
| PKG_REGISTRO |  | X | X |  | X |  |
| PKG_SUPERVISION |  |  | X |  | X |  |
| PROPIEDAD_VEHICULO | S | IS | IS |  | IS |  |
| PR_ANALIZAR_HISTORIAL |  |  | X | X | X |  |
| PR_GENERAR_ALERTAS_EXCESO |  |  |  |  | X |  |
| PR_REFRESCAR_RESUMEN |  |  |  |  | X |  |
| PR_REPORTE_ESTADISTICO |  |  | X | X | X |  |
| RECEPCION_COMBUSTIBLE | S | IS | S | S | IS |  |
| REGLA_DETECCION | S | S | S | S | ISU |  |
| SOLICITUD_DESBLOQUEO | S | S | S | S | S |  |
| SUBVENCION_COMBUSTIBLE | S | S | S | S | ISU |  |
| SURTIDOR | S | S | S | S | ISU |  |
| TIPO_ALERTA | S | S | S | S | ISU |  |
| TIPO_VEHICULO | S | S | S | S | ISU |  |
| VEHICULO | S | IS | IS |  | IS |  |
| VW_ALERTAS_DETALLE | S | S | S | S | S |  |
| VW_BALANCE_INVENTARIO_ESTACION | S | S | S | S | S |  |
| VW_CONSUMO_PROPIETARIO |  |  | S | S | S |  |
| VW_KPI01_ESPERADO_REAL |  | S | S | S | S |  |
| VW_KPI02_DOBLE_TANQUE |  | S | S | S | S |  |
| VW_KPI03_CONSUMO_CILINDRADA |  | S | S | S | S |  |
| VW_KPI04_BALANCE_VOLUMETRICO |  | S | S | S | S |  |
| VW_KPI05_RENDIMIENTO_ESTACION |  | S | S | S | S |  |
| VW_KPI06_AUTONOMIA |  | S | S | S | S |  |
| VW_KPI07_CARGA_CRUZADA |  | S | S | S | S |  |
| VW_KPI08_CONCENTRACION |  | S | S | S | S |  |
| VW_KPI09_ATENCION_SOLICITUDES |  | S | S | S | S |  |
| VW_KPI10_ANOMALIAS_REGLA |  | S | S | S | S |  |
| VW_KPI11_HORARIO |  | S | S | S | S |  |
| VW_KPI12_GESTION_ALERTAS |  | S | S | S | S |  |
| VW_MI_PERFIL | S | S | S | S | S |  |
| VW_PERSONA_ENMASCARADA | S | S | S | S | S |  |
| VW_RESUMEN_SUBVENCION_ESTACION | S | S | S | S | S |  |

Permisos de sistema y vistas del diccionario:

- **ROL_AUDITORIA** (sistema): CREATE SESSION
- **ROL_DBA_TRAZIA** (sistema): CREATE SESSION
- **ROL_EMPLEADO** (sistema): CREATE SESSION
- **ROL_ESTACION** (sistema): CREATE SESSION
- **ROL_SUPERVISOR** (sistema): CREATE SESSION
- **TRAZIA_PORTAL** (sistema): CREATE SESSION
- **ROL_DBA_TRAZIA** (SELECT sobre vistas de SYS): DBA_DATA_FILES, DBA_TABLESPACES, DBA_TABLESPACE_USAGE_METRICS, DBA_TEMP_FILES, V_$CON_SYSMETRIC, V_$DATABASE, V_$INSTANCE, V_$IOSTAT_FILE, V_$LOG, V_$OSSTAT, V_$RESOURCE_LIMIT, V_$SESSION, V_$SQLAREA, V_$SYSMETRIC, V_$SYSSTAT, V_$SYSTEM_EVENT
- **ROL_AUDITORIA** (roles recibidos): AUDIT_VIEWER
