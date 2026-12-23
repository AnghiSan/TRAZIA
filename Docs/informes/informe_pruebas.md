# TRAZIA - Informe de pruebas

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Informe de pruebas (formato ID / requisito / precondición / pasos / esperado / obtenido / estado / evidencia) |
| Versión | 3.0 |
| Fecha de ejecución | 21/12/2026, 23:49 (hora del servidor de pruebas, UTC) |
| Responsable | Integrante 3 (Aplicación y seguridad), con todo el equipo |
| Entorno | Docker Compose: trazia-oracle (gvenzl/oracle-free, Oracle 23ai Free) + trazia-app (Flask/waitress) |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | Evidencias en texto (evidence/) |
| 3.0 | 21/12/2026 | Informe formal TST-xxx generado de las salidas reales de las pruebas |

## Contenido

1. Resumen · 2. Cómo se repiten · 3. Pruebas de base de datos · 4. Pruebas de la web · 5. Pruebas de operación · 6. Aislamiento de las pruebas

## 1. Resumen

| Conjunto | Pruebas | OK | Fallas | Evidencia |
|---|---:|---:|---:|---|
| Base de datos (`tests/test_bd.py`) | 90 | 90 | 0 | `evidence/pruebas_bd.txt` |
| Web (`tests/test_web.py`) | 41 | 41 | 0 | `evidence/pruebas_web.txt` |
| KPI (`tests/validar_kpi.py`) | 13 | 13 | 0 | `evidence/validacion_kpi.txt` |
| Operación (instalación, respaldo, restauración, persistencia, retención) | 5 | 5 | 0 | ver sección 5 |

Durante la preparación de esta versión, las pruebas encontraron 3 defectos reales que se corrigieron antes de la corrida final: (1) la desinstalación podía fallar a medias sin avisar (antes lo ocultaba `|| true`); (2) después de una restauración, las políticas de auditoría sobre tablas dejaban de registrar; (3) el job de retención de auditoría tenía un error de sintaxis (PLS-00103).

## 2. Cómo se repiten

```
bash deploy/instalar_bd.sh
docker compose up -d --build app
python tests/test_bd.py
python tests/test_web.py
python tests/validar_kpi.py
```

## 3. Pruebas de base de datos

| ID | Requisito | Precondición | Pasos (lo que hace la prueba) | Resultado esperado | Obtenido | Estado | Evidencia |
|---|---|---|---|---|---|---|---|
| TST-BD-001 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | persona: 1,067 filas (minimo 1,000) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-002 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | vehiculo: 1,506 filas (minimo 1,500) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-003 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | estacion: 20 filas (minimo 20) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-004 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | carga: 66,915 filas (minimo 50,000) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-005 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | historia de 6.0 meses | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-006 | RNF-11 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1. Datos cargados | todos los objetos del esquema VALIDOS (la vista materializada se refresca a pedido) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-007 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | FUNCIONARIO ya no tiene la columna obsoleta clave_hash (la clave es la de Oracle) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-008 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | HISTORIAL: todos los registros tienen fecha_evento | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-009 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | HISTORIAL: los datos historicos guardan la fecha del evento (distinta de la fecha de auditoria) | 67,897 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-010 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | HISTORIAL: fecha_evento de cada alta de carga = fecha_hora de la carga | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-011 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | HISTORIAL polimorfico: ningun registro apunta a una fila que no existe | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-012 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | RECEPCION: saldo inicial y conteo fisico sin placa de cisterna | (110, 110) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-013 | RF-09, RF-12 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 1b. Modelo corregido (auditoria critica) | RECEPCION de cisterna sin placa: rechazada por ck_recepcion_cisterna | ORA-02290: check constraint (TRAZIA_OWNER.CK_RECEPCION_CISTERNA) violated | OK | `evidence/pruebas_bd.txt` |
| TST-BD-014 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | EMPLEADO no puede insertar directo en CARGA | ORA-41900: missing INSERT privilege on "TRAZIA_OWNER"."CARGA" | OK | `evidence/pruebas_bd.txt` |
| TST-BD-015 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | EMPLEADO no puede cambiar ALERTA | ORA-41900: missing UPDATE privilege on "TRAZIA_OWNER"."ALERTA" | OK | `evidence/pruebas_bd.txt` |
| TST-BD-016 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | AUDITORIA no ve la tabla PERSONA (datos personales) | ORA-00942: table or view "TRAZIA_OWNER"."PERSONA" does not exist | OK | `evidence/pruebas_bd.txt` |
| TST-BD-017 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | AUDITORIA ve el CI enmascarado | ('22****71',) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-018 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | EMPLEADO lee PERSONA (lectura auditada por pol_trazia_lectura_sensible) | 1067 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-019 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | cuenta del PORTAL no lee tablas (solo pkg_portal) | ORA-00942: table or view "TRAZIA_OWNER"."CARGA" does not exist | OK | `evidence/pruebas_bd.txt` |
| TST-BD-020 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | cuenta duena TRAZIA_OWNER bloqueada | ORA-28000: The account is locked; login denied. | OK | `evidence/pruebas_bd.txt` |
| TST-BD-021 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | SYSTEM no tiene roles de TRAZIA | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-022 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | existen exactamente 5 roles ROL_* | 5 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-023 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | ROL_DBA_TRAZIA ya no tiene SELECT_CATALOG_ROLE (permisos puntuales) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-024 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | ROL_DBA_TRAZIA tiene SELECT puntual sobre las vistas de monitoreo | 16 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-025 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | politica de claves: rechaza clave debil al crear personal | ORA-20041: La clave debe tener al menos 9 caracteres: 2 mayusculas, 2 minusculas, 2 num... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-026 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | HISTORIAL inmutable (ni SYSTEM puede modificarlo) | ORA-20030: RA-06: Violación de seguridad. Los registros de auditoría en HISTORIAL son i... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-027 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | SUPERVISOR no puede borrar HISTORIAL | ORA-41900: missing DELETE privilege on "TRAZIA_OWNER"."HISTORIAL" | OK | `evidence/pruebas_bd.txt` |
| TST-BD-028 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | AUDITORIA no puede borrar la auditoria de Oracle | ORA-00942: table or view does not exist | OK | `evidence/pruebas_bd.txt` |
| TST-BD-029 | RNF-04, RF-08, RF-11, RF-16 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 2. Seguridad (minimo privilegio) | AUDITORIA puede LEER la auditoria de Oracle | (1833,) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-030 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | huella equivocada: carga rechazada | ORA-20016: La huella no coincide con ninguna huella activa de la persona con CI 2100791... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-031 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | empleado no registra en surtidor de otra estacion | ORA-20002: Solo puede registrar cargas en los surtidores de su estacion. | OK | `evidence/pruebas_bd.txt` |
| TST-BD-032 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | carga normal con huella: VALIDA | carga 66916 VALIDA | OK | `evidence/pruebas_bd.txt` |
| TST-BD-033 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | carga mayor al tanque: BLOQUEADA | carga 66917 BLOQUEADA: RD-01 Volumen diario por vehiculo (detectado 68.2, umbral 63)/RD... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-034 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | alerta RD-06 generada | RD-01 Volumen diario por vehiculo (detectado 68.2, umbral 63)/RD-04 Porcentaje de tanqu... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-035 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | el vehiculo queda BLOQUEADO | BLOQUEADO | OK | `evidence/pruebas_bd.txt` |
| TST-BD-036 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | vehiculo bloqueado: siguiente carga rechazada | ORA-20010: RN-06: El vehículo 1001-TBA esta en estado BLOQUEADO (Alerta #1110 RD-01: Vo... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-037 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: clave incorrecta no entra | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-038 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: crear/recuperar cuenta con CI + nacimiento + celular y entrar | 17 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-039 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: un hash con formato invalido es rechazado | ORA-20064: Formato de clave no valido. | OK | `evidence/pruebas_bd.txt` |
| TST-BD-040 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: entra tambien con el correo | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-041 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: datos que no coinciden | mensaje generico -> ORA-20060: Los datos no coinciden con una persona registrada. Verif... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-042 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | portal: solicitud de desbloqueo creada | 404 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-043 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | supervisor aprueba: vehiculo ACTIVO de nuevo | ACTIVO | OK | `evidence/pruebas_bd.txt` |
| TST-BD-044 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | supervisor de otra estacion no toca esa alerta | ORA-20003: Solo puede actuar sobre cargas, alertas y bloqueos de su estacion. | OK | `evidence/pruebas_bd.txt` |
| TST-BD-045 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | Cochabamba | Santa Cruz en segundos: BLOQUEADA por RD-05 -> RD-05 Desplazamiento imposible (detectad... | OK | `evidence/pruebas_bd.txt` |
| TST-BD-046 | RF-02, RF-03, RF-04, RF-06, RF-07, RF-10 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 3. Motor de deteccion: cualquier alerta bloquea | bidones 40 L + 30 L: segunda BLOQUEADA (RD-07) y persona BLOQUEADA | VALIDA/BLOQUEADA/BLOQUEADO RD-07 Volumen en bidones por persona (detectado 70, umbral 60) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-047 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | fn_consumo_acumulado y fn_diferencia_esperado_real responden | (1899.16, 30.38) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-048 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | fn_clasificar_alerta clasifica | ('ALTA',) | OK | `evidence/pruebas_bd.txt` |
| TST-BD-049 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | pr_reporte_estadistico devuelve filas | 56 filas | OK | `evidence/pruebas_bd.txt` |
| TST-BD-050 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | pr_analizar_historial (desviacion >= 50%) | 41 vehiculos | OK | `evidence/pruebas_bd.txt` |
| TST-BD-051 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | pr_generar_alertas_exceso (RD-09) ejecuta | 0 alertas nuevas | OK | `evidence/pruebas_bd.txt` |
| TST-BD-052 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_consumo_propietario tiene datos | 1005 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-053 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | mv_consumo_diario_estacion tiene datos | 8829 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-054 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi01_esperado_real tiene datos | 4 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-055 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi02_doble_tanque tiene datos | 4 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-056 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi03_consumo_cilindrada tiene datos | 5 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-057 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi04_balance_volumetrico tiene datos | 57 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-058 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi05_rendimiento_estacion tiene datos | 20 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-059 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi06_autonomia tiene datos | 57 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-060 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi07_carga_cruzada tiene datos | 28 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-061 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi08_concentracion tiene datos | 4 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-062 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi09_atencion_solicitudes tiene datos | 7 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-063 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi10_anomalias_regla tiene datos | 10 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-064 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi11_horario tiene datos | 168 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-065 | RF-13 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 4. PL/SQL analitico | vw_kpi12_gestion_alertas tiene datos | 3 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-066 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | inicio de sesion con clave incorrecta es rechazado | ORA-01017: invalid credential or not authorized; logon denied | OK | `evidence/pruebas_bd.txt` |
| TST-BD-067 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | 6 politicas de auditoria de TRAZIA activas | 6 | OK | `evidence/pruebas_bd.txt` |
| TST-BD-068 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_SESIONES: action_name = 'LOGON' | 39 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-069 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_SESIONES: action_name = 'LOGON' AND dbusername = 'TRAZIA_PORTAL' | 5 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-070 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_LECTURA_SENSIBLE: object_name = 'VW_PERSONA_ENMASCARADA' AND dbusername = 'AUDITOR1' | 4 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-071 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_LECTURA_SENSIBLE: object_name = 'PERSONA' AND action_name = 'SELECT' | 198 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-072 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_SESIONES: action_name = 'LOGOFF' | 32 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-073 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_LOGON_FALLIDO: return_code = 1017 | 4 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-074 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_DML_CRITICOS: object_name = 'CARGA' AND action_name = 'INSERT' | 14 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-075 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_DML_CRITICOS: object_name = 'SOLICITUD_DESBLOQUEO' | 4 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-076 | RNF-08 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 5. Auditoria de Oracle (Unified Auditing) | POL_TRAZIA_ADMIN: object_name = 'PKG_SUPERVISION' | 6 registros | OK | `evidence/pruebas_bd.txt` |
| TST-BD-077 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$OSSTAT (CPU/RAM del servidor) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-078 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$SYSMETRIC | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-079 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$SESSION | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-080 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee DBA_TABLESPACE_USAGE_METRICS | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-081 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$SQLAREA (top SQL) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-082 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$SYSTEM_EVENT (esperas) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-083 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$CON_SYSMETRIC (metricas de la PDB) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-084 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$IOSTAT_FILE (I/O por tipo de archivo) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-085 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$RESOURCE_LIMIT (concurrencia) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-086 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee DBA_DATA_FILES (volumen) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-087 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA lee V$LOG (redo) | como se esperaba | OK | `evidence/pruebas_bd.txt` |
| TST-BD-088 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | DBA de TRAZIA no lee otras vistas del diccionario (DBA_USERS): minimo privilegio | ORA-00942: table or view "SYS"."DBA_USERS" does not exist | OK | `evidence/pruebas_bd.txt` |
| TST-BD-089 | RF-15 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 6. Monitoreo (como ADMIN_BD) | SUPERVISOR no lee las vistas de monitoreo | ORA-00942: table or view "SYS"."V_$SESSION" does not exist | OK | `evidence/pruebas_bd.txt` |
| TST-BD-090 | RNF-01, RNF-02 | TRAZIA instalado limpio (deploy/instalar_bd.sh); Oracle encendido | 7. Rendimiento: indice idx_carga_fecha (cargas por fecha) | con el indice la consulta es mas rapida (2.381 | 0.239 ms, 10.0 veces) | OK | `evidence/pruebas_bd.txt` |

## 4. Pruebas de la web

| ID | Requisito | Precondición | Pasos (lo que hace la prueba) | Resultado esperado | Obtenido | Estado | Evidencia |
|---|---|---|---|---|---|---|---|
| TST-WEB-001 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | GET /login responde 200 | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-002 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | diseño TRAZIA: logo, foto y botones del diseño | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-003 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | cabecera Content-Security-Policy | default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; script-src ... | OK | `evidence/pruebas_web.txt` |
| TST-WEB-004 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | cabecera X-Frame-Options | DENY | OK | `evidence/pruebas_web.txt` |
| TST-WEB-005 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | cabecera X-Content-Type-Options | nosniff | OK | `evidence/pruebas_web.txt` |
| TST-WEB-006 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | cabecera Referrer-Policy | same-origin | OK | `evidence/pruebas_web.txt` |
| TST-WEB-007 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | foto de la estacion disponible | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-008 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | POST sin token CSRF es rechazado (400) | 400 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-009 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | clave incorrecta: mensaje generico | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-010 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | usuario inexistente: el MISMO mensaje (no revela si existe) | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-011 | RF-01, RNF-07 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Pantalla de acceso y seguridad HTTP | sin sesion, /indicadores redirige al inicio de sesion | 302 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-012 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | ADMIN_BD (usuario): inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-013 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 16 pantallas del menu sin error | /, /admin, /alertas, /cargas, /cargas/nueva, /dashboard, /estaciones, /historial, /indi... | OK | `evidence/pruebas_web.txt` |
| TST-WEB-014 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | dashboard: 12 indicadores, 4 integrantes | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-015 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | monitoreo: CPU, RAM, tablespaces, esperas y SQL | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-016 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | monitoreo: volumen, E/S de disco, concurrencia y SQL más lentos | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-017 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | historial muestra fecha del evento y fecha de auditoría | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-018 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | detalle de alerta | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-019 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | exportar CSV | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-020 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | SUP_SOPOCACHI (correo): inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-021 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 13 pantallas del menu sin error | /, /alertas, /cargas, /cargas/nueva, /dashboard, /estaciones, /historial, /indicadores,... | OK | `evidence/pruebas_web.txt` |
| TST-WEB-022 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | EMP_CALACALA (celular): inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-023 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 6 pantallas del menu sin error | /, /alertas, /cargas, /cargas/nueva, /personas, /vehiculos | OK | `evidence/pruebas_web.txt` |
| TST-WEB-024 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | EST_SOPOCACHI: inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-025 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 11 pantallas del menu sin error | /, /admin, /alertas, /cargas, /dashboard, /estaciones, /indicadores, /personas, /report... | OK | `evidence/pruebas_web.txt` |
| TST-WEB-026 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | AUDITOR1: inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-027 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 8 pantallas del menu sin error | /, /alertas, /cargas, /historial, /indicadores, /personas, /reportes, /solicitudes | OK | `evidence/pruebas_web.txt` |
| TST-WEB-028 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | auditoria NO entra a monitoreo | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-029 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | SUP_CALACALA: inicia sesion | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-030 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | 13 pantallas del menu sin error | /, /alertas, /cargas, /cargas/nueva, /dashboard, /estaciones, /historial, /indicadores,... | OK | `evidence/pruebas_web.txt` |
| TST-WEB-031 | RNF-12, RF-15 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Recorrido de pantallas por rol (sin errores 500) | total de errores 500 en todas las pantallas = 0 | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-032 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | usuario de demostracion entra con su CI y ve su portal | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-033 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | al entrar, su clave antigua (SHA-256) se migro a PBKDF2-SHA256 | P3$pbkdf2_sha256$600000$ | OK | `evidence/pruebas_web.txt` |
| TST-WEB-034 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | vuelve a entrar con la clave ya migrada | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-035 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | clave mala con hash PBKDF2: mensaje generico | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-036 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | entra tambien con su correo | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-037 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | crear cuenta con datos que no coinciden: rechazado con mensaje generico | como se esperaba | OK | `evidence/pruebas_web.txt` |
| TST-WEB-038 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | crear cuenta nueva (CI + nacimiento + celular) | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-039 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | entra con su celular y la clave nueva | 200 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-040 | RF-10, RF-11, RNF-05 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Portal del usuario | la cuenta nueva guarda la clave con PBKDF2-SHA256 (600.000 iteraciones) | P3$pbkdf2_sha256$600000$wbl0 | OK | `evidence/pruebas_web.txt` |
| TST-WEB-041 | RNF-06 | TRAZIA instalado y la web en marcha (docker compose up -d app) | Limite de intentos de inicio de sesion | tras 10 intentos fallidos el equipo debe esperar (429) | [200, 200, 200, 200, 200, 200, 200, 429, 429, 429, 429, 429] | OK | `evidence/pruebas_web.txt` |

## 5. Pruebas de operación

| ID | Requisito | Precondición | Pasos | Resultado esperado | Obtenido | Estado | Evidencia |
|---|---|---|---|---|---|---|---|
| TST-OP-001 | RNF-11 | Instalación anterior presente | `bash deploy/instalar_bd.sh` (desinstala y reinstala) | Termina sin errores; validación de datos OK; 6 políticas | 7 min 45 s, VALIDACION DE DATOS: OK, 6 políticas | OK | `evidence/instalacion.log`, `evidence/desinstalacion.log` |
| TST-OP-002 | RF-17 | TRAZIA instalado | `bash deploy/backup.sh` | Dump, log y conteos por tabla; permisos 600 | 17 MB, 19 tablas contadas | OK | `evidence/restauracion.txt` |
| TST-OP-003 | RF-17, RNF-10 | Respaldo de TST-OP-002 | `bash deploy/restaurar.sh backups/<archivo>.dmp` | 0 objetos inválidos, job presente, conteos iguales, auditoría reactivada | 0 inválidos, 18 tablas iguales, 6 políticas, lectura de PERSONA auditada | OK | `evidence/restauracion.txt` |
| TST-OP-004 | RNF-09 | Datos con 66.920 cargas | `docker compose stop`, `rm -f`, `up -d` | Mismo número de cargas; web responde | 66.920 antes y después; HTTP 200 | OK | `evidence/persistencia.txt` |
| TST-OP-005 | C-16 (retención) | Auditoría con registros | `database/07_retencion_auditoria.sql` y ejecutar el job | Job creado y ejecutado sin error; no borra registros de menos de 365 días | SUCCEEDED; 15.859 registros conservados | OK | `evidence/retencion_auditoria.txt` |
| TST-KPI-001 | RF-13 | TRAZIA instalado | `python tests/validar_kpi.py` | Cada vista KPI coincide con el cálculo sobre tablas base | 13 de 13 comparaciones OK | OK | `evidence/validacion_kpi.txt` |

## 6. Aislamiento de las pruebas

`test_bd.py` anota el conteo de cada tabla **antes** y **después**. En la corrida final: cargas 66.915 →
66.920 (+5), alertas +5, historial +16, solicitudes +1. Las pruebas usan un vehículo y personas sin cargas
recientes, así que no alteran los casos de demostración. Para volver al estado limpio basta con
`bash deploy/instalar_bd.sh`.
