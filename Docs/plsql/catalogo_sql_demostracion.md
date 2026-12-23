# TRAZIA - Catálogo de consultas SQL de demostración

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Consultas para la defensa: qué muestran y resultado real |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsable | Integrante 1 (Base de datos) e Integrante 4 (Datos y BI) |
| Cómo ejecutarlas | Como SYSTEM con `ALTER SESSION SET CURRENT_SCHEMA = TRAZIA_OWNER;` (o como ADMIN_BD). Resultados del 21/12/2026, 66.919 cargas |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 3.0 | 21/12/2026 | Primera versión, con resultados reales ejecutados en Oracle |

## Contenido

- SQL-01 Cargas por estado (motor de reglas)
- SQL-02 Cada carga bloqueada tiene su alerta
- SQL-03 Alertas por regla (JOIN de 3 tablas)
- SQL-04 Ventana móvil de 24 h (función analítica)
- SQL-05 Ranking de estaciones (RANK)
- SQL-06 Funciones PL/SQL propias en SQL
- SQL-07 Historial: fecha del evento vs fecha de auditoría
- SQL-08 Personas vs cuentas
- SQL-09 Inventario: balance por estación
- SQL-10 Datos enmascarados para auditoría
- SQL-11 Auditoría de Oracle por política
- SQL-12 Vehículos bloqueados con solicitud pendiente

## SQL-01 · Cargas por estado (motor de reglas)

Cuántas cargas quedaron válidas y cuántas bloqueadas.

```sql
SELECT estado, COUNT(*) AS cargas, ROUND(SUM(cantidad_litros)) AS litros 
  FROM carga 
 GROUP BY estado 
 ORDER BY 1;
```

Resultado:

| estado | cargas | litros |
|---|---|---|
| BLOQUEADA | 994 | 70,549 |
| VALIDA | 65,925 | 3,260,427 |

## SQL-02 · Cada carga bloqueada tiene su alerta

Comprueba la regla «cualquier alerta bloquea» (debe dar 0).

```sql
SELECT COUNT(*) AS bloqueadas_sin_alerta 
  FROM carga c 
 WHERE c.estado = 'BLOQUEADA' AND NOT EXISTS (SELECT 1 
  FROM alerta a 
 WHERE a.id_carga = c.id_carga);
```

Resultado:

| bloqueadas_sin_alerta |
|---|
| 0 |

## SQL-03 · Alertas por regla (JOIN de 3 tablas)

Qué reglas se disparan más.

```sql
SELECT rd.codigo, ta.nivel_riesgo, COUNT(*) AS alertas 
  FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta 
 GROUP BY rd.codigo, ta.nivel_riesgo 
 ORDER BY alertas DESC FETCH FIRST 5 ROWS ONLY;
```

Resultado:

| codigo | nivel_riesgo | alertas |
|---|---|---|
| RD-01-PROP | ALTO | 875 |
| RD-01 | ALTO | 46 |
| RD-09 | ALTO | 45 |
| RD-04 | ALTO | 33 |
| RD-03 | MEDIO | 28 |

## SQL-04 · Ventana móvil de 24 h (función analítica)

Vehículos con más litros en 24 h, como evalúa RD-01.

```sql
SELECT placa, MAX(litros_24h) AS max_litros_24h 
  FROM (SELECT v.placa, SUM(c.cantidad_litros) OVER (PARTITION BY c.id_vehiculo 
 ORDER BY c.fecha_hora RANGE BETWEEN INTERVAL '1' DAY PRECEDING AND CURRENT ROW) AS litros_24h 
  FROM carga c JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo) 
 GROUP BY placa 
 ORDER BY 2 DESC FETCH FIRST 5 ROWS ONLY;
```

Resultado:

| placa | max_litros_24h |
|---|---|
| 1709-THB | 400.28 |
| 2322-TWY | 348.88 |
| 1097-TTD | 326.48 |
| 1175-TTG | 311.15 |
| 1587-TPW | 310.17 |

## SQL-05 · Ranking de estaciones (RANK)

Estaciones por litros de los últimos 30 días.

```sql
SELECT estacion, litros_30d, RANK() OVER (ORDER BY litros_30d DESC) AS puesto 
  FROM vw_kpi05_rendimiento_estacion 
 ORDER BY puesto FETCH FIRST 5 ROWS ONLY;
```

Resultado:

| estacion | litros_30d | puesto |
|---|---|---|
| Estacion Cuarto Anillo | 41,188 | 1 |
| Estacion Oruro Centro | 40,373 | 2 |
| Estacion Plan 3000 | 39,807 | 3 |
| Estacion Oruro Norte | 35,040 | 4 |
| Estacion Blanco Galindo | 34,989 | 5 |

## SQL-06 · Funciones PL/SQL propias en SQL

Consumo acumulado y diferencia contra lo esperado de un vehículo.

```sql
SELECT v.placa, fn_consumo_acumulado(v.id_vehiculo, SYSDATE - 30) AS litros_30d, fn_diferencia_esperado_real(v.id_vehiculo, 30) AS dif_vs_esperado 
  FROM vehiculo v 
 WHERE v.placa = '2345-ABC';
```

Resultado:

| placa | litros_30d | dif_vs_esperado |
|---|---|---|
| 2345-ABC | 65 | -85.42 |

## SQL-07 · Historial: fecha del evento vs fecha de auditoría

Los datos históricos conservan la fecha simulada del evento.

```sql
SELECT tabla_afectada, COUNT(*) AS registros, TO_CHAR(MIN(fecha_evento), 'DD/MM/YYYY') AS evento_desde, TO_CHAR(MAX(fecha_evento), 'DD/MM/YYYY') AS evento_hasta, TO_CHAR(MIN(fecha_hora), 'DD/MM/YYYY') AS auditado_desde 
  FROM historial 
 GROUP BY tabla_afectada 
 ORDER BY 2 DESC;
```

Resultado:

| tabla_afectada | registros | evento_desde | evento_hasta | auditado_desde |
|---|---|---|---|---|
| CARGA | 67,913 | 21/06/2026 | 21/12/2026 | 21/12/2026 |
| VEHICULO | 1,911 | 21/06/2026 | 21/12/2026 | 21/12/2026 |
| ALERTA | 976 | 21/06/2026 | 21/12/2026 | 21/12/2026 |
| SOLICITUD_DESBLOQUEO | 416 | 21/06/2026 | 21/12/2026 | 21/12/2026 |
| FUNCIONARIO | 62 | 21/12/2026 | 21/12/2026 | 21/12/2026 |
| PERSONA | 58 | 06/07/2026 | 21/12/2026 | 21/12/2026 |
| REGLA_DETECCION | 10 | 21/12/2026 | 21/12/2026 | 21/12/2026 |

## SQL-08 · Personas vs cuentas

Una PERSONA no es una cuenta: solo los funcionarios tienen cuenta Oracle y solo quienes tienen clave entran al portal.

```sql
SELECT (SELECT COUNT(*) 
  FROM persona) AS personas, (SELECT COUNT(*) 
  FROM funcionario) AS cuentas_personal, (SELECT COUNT(*) 
  FROM persona 
 WHERE clave_portal IS NOT NULL) AS con_cuenta_portal 
  FROM dual;
```

Resultado:

| personas | cuentas_personal | con_cuenta_portal |
|---|---|---|
| 1,067 | 62 | 9 |

## SQL-09 · Inventario: balance por estación

Saldo teórico contra el conteo físico.

```sql
SELECT estacion, combustible, saldo_teorico_litros, conteo_fisico, diferencia_litros 
  FROM vw_kpi04_balance_volumetrico 
 ORDER BY diferencia_litros FETCH FIRST 5 ROWS ONLY;
```

Resultado:

| estacion | combustible | saldo_teorico_litros | conteo_fisico | diferencia_litros |
|---|---|---|---|---|
| Estacion Tupuraya | Gasolina Especial | 30,845.03 | 28,086 | -2,759.03 |
| Estacion Oruro Centro | Gasolina Especial | 30,883.34 | 28,162 | -2,721.34 |
| Estacion Oruro Centro | Diesel Oil | 31,380.28 | 30,706 | -674.28 |
| Estacion Sarco | Diesel Oil | 31,112.29 | 30,514 | -598.29 |
| Estacion Blanco Galindo | Diesel Oil | 31,064.11 | 30,548 | -516.11 |

## SQL-10 · Datos enmascarados para auditoría

Lo que ve ROL_AUDITORIA en lugar de PERSONA.

```sql
SELECT ci_enmascarado, estado 
  FROM vw_persona_enmascarada FETCH FIRST 3 ROWS ONLY;
```

Resultado:

| ci_enmascarado | estado |
|---|---|
| 21****91 | ACTIVO |
| 21****82 | ACTIVO |
| 21****73 | ACTIVO |

## SQL-11 · Auditoría de Oracle por política

Registros de la auditoría unificada de TRAZIA.

```sql
SELECT unified_audit_policies AS politica, COUNT(*) AS registros 
  FROM unified_audit_trail 
 WHERE unified_audit_policies LIKE '%TRAZIA%' 
 GROUP BY unified_audit_policies 
 ORDER BY 2 DESC FETCH FIRST 6 ROWS ONLY;
```

Resultado:

| politica | registros |
|---|---|
| POL_TRAZIA_CUENTAS | 832 |
| POL_TRAZIA_ADMIN | 529 |
| POL_TRAZIA_LECTURA_SENSIBLE | 264 |
| POL_TRAZIA_SESIONES | 122 |
| POL_TRAZIA_DML_CRITICOS | 55 |
| POL_TRAZIA_LOGON_FALLIDO, POL_TRAZIA_SESIONES | 14 |

## SQL-12 · Vehículos bloqueados con solicitud pendiente

Lo que el supervisor debe atender.

```sql
SELECT v.placa, s.estado, TO_CHAR(s.fecha_solicitud, 'DD/MM/YYYY HH24:MI') AS pedida 
  FROM solicitud_desbloqueo s JOIN vehiculo v ON v.id_vehiculo = s.id_vehiculo 
 WHERE s.estado = 'PENDIENTE' 
 ORDER BY s.fecha_solicitud FETCH FIRST 5 ROWS ONLY;
```

Resultado:

| placa | estado | pedida |
|---|---|---|
| 2178-TIT | PENDIENTE | 10/12/2026 01:04 |
| 1578-TGW | PENDIENTE | 10/12/2026 06:13 |
| 1823-TRF | PENDIENTE | 11/12/2026 06:13 |
| 1636-TMY | PENDIENTE | 11/12/2026 11:28 |
| 2127-TJR | PENDIENTE | 12/12/2026 02:28 |
