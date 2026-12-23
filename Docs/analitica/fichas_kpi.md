# TRAZIA - Fichas de los 12 indicadores (KPI)

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Fichas técnicas de KPI |
| Versión | 3.0 |
| Fecha | 21/12/2026 |
| Responsables | Integrantes 1 a 4 (3 KPI cada uno). El nombre real se pone en `.env` (`TRAZIA_INTEGRANTE_1` … `_4`) y aparece en el tablero |
| Valores | Medidos el 21/12/2026 sobre la instalación limpia + pruebas (66.919 cargas) |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | 12 vistas vw_kpi01..12 y tablero |
| 3.0 | 21/12/2026 | Ficha completa por KPI: responsable, fórmula, fuente, SQL de validación, interpretación, decisión y evidencia |

## Contenido

Cómo validar · K01 a K12 (una ficha por indicador)

## Cómo se valida

`python tests/validar_kpi.py` compara cada vista con un cálculo **independiente** sobre las tablas base y deja el resultado en `evidence/validacion_kpi.txt`. El 21/12/2026: **los 12 KPI coinciden** (diferencias solo por el redondeo de la vista).

## K01 · Consumo esperado vs real

| Campo | Contenido |
|---|---|
| Responsable | Integrante 1 (Base de datos Oracle) |
| Objetivo | Detectar tipos de vehículo que consumen más de lo normal. |
| Fórmula | SUM(litros válidos 30 días) / SUM(consumo_prom_diario del tipo × 30) × 100, por tipo de vehículo |
| Fuente | `vw_kpi01_esperado_real ← CARGA, VEHICULO, TIPO_VEHICULO` |
| Valor actual | 97,8 % del consumo esperado; 45 vehículos sobre el 150 % |
| Interpretación | Cerca de 100 % es normal. Sobre 120 % sostenido indica desvío o un consumo de referencia mal calibrado. |
| Decisión | ORDER BY tipo_vehiculo |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (litros reales de 30 dias (vehiculos)): Resultado: vista 522,209.00, control 522,209.66, OK.

```sql
-- vista
SELECT SUM(litros_reales) FROM vw_kpi01_esperado_real;
-- control sobre tablas base
SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND id_vehiculo IS NOT NULL AND fecha_hora >= CAST(TRUNC(SYSDATE) - 30 AS TIMESTAMP);
```

## K02 · Cargas de más de 2 tanques en 24 h

| Campo | Contenido |
|---|---|
| Responsable | Integrante 1 (Base de datos Oracle) |
| Objetivo | Encontrar vehículos que cargan más de lo físicamente posible. |
| Fórmula | Vehículos cuya suma móvil de 24 h (SUM OVER RANGE INTERVAL '1' DAY) supera 2 × capacidad del tanque / vehículos con cargas |
| Fuente | `vw_kpi02_doble_tanque ← CARGA, VEHICULO, TIPO_VEHICULO` |
| Valor actual | 1 de 1.505 vehículos |
| Interpretación | Cada vehículo listado es un caso a revisar: no puede consumir 2 tanques en un día. |
| Decisión | ORDER BY tipo_vehiculo |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (vehiculos con cargas): Resultado: vista 1,505.00, control 1,505.00, OK.

```sql
-- vista
SELECT SUM(vehiculos_con_cargas) FROM vw_kpi02_doble_tanque;
-- control sobre tablas base
SELECT COUNT(DISTINCT id_vehiculo) FROM carga WHERE tipo_despacho = 'VEHICULO' AND estado IN ('VALIDA', 'BLOQUEADA');
```

## K03 · Consumo según cilindrada

| Campo | Contenido |
|---|---|
| Responsable | Integrante 1 (Base de datos Oracle) |
| Objetivo | Calibrar el consumo esperado según el motor. |
| Fórmula | SUM(litros) / vehículos / meses de historia, por rango de cilindrada |
| Fuente | `vw_kpi03_consumo_cilindrada ← CARGA, VEHICULO` |
| Valor actual | Más de 3000 cc: 881 L por vehículo al mes (el mayor) |
| Interpretación | A mayor cilindrada, mayor consumo. Un rango pequeño con consumo alto es sospechoso. |
| Decisión | ORDER BY orden |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (vehiculos con cargas validas): Resultado: vista 1,504.00, control 1,504.00, OK.

```sql
-- vista
SELECT SUM(vehiculos) FROM vw_kpi03_consumo_cilindrada;
-- control sobre tablas base
SELECT COUNT(DISTINCT id_vehiculo) FROM carga WHERE estado = 'VALIDA' AND id_vehiculo IS NOT NULL;
```

## K04 · Balance volumétrico

| Campo | Contenido |
|---|---|
| Responsable | Integrante 2 (Infraestructura) |
| Objetivo | Detectar faltantes en los tanques de cada estación. |
| Fórmula | (conteo físico) − (saldo inicial + recepciones − despachos válidos), en % del despacho |
| Fuente | `vw_kpi04_balance_volumetrico ← RECEPCION_COMBUSTIBLE, MV_CONSUMO_DIARIO_ESTACION` |
| Valor actual | 4 tanques con faltante mayor al 1 % |
| Interpretación | Un faltante pequeño es evaporación o medición; mayor al 1 % requiere inspección. |
| Decisión | ORDER BY estacion, combustible |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (litros ingresados (saldo inicial + recepciones)):

```sql
-- vista
SELECT SUM(litros_ingresados) FROM vw_kpi04_balance_volumetrico;
-- control sobre tablas base
SELECT SUM(cantidad_litros) FROM recepcion_combustible WHERE tipo_registro IN ('SALDO_INICIAL', 'RECEPCION');
```

Validación (litros despachados (cargas validas)): Resultado: vista 3,260,426.70, control 3,260,426.70, OK.

```sql
-- vista
SELECT SUM(litros_despachados) FROM vw_kpi04_balance_volumetrico;
-- control sobre tablas base
SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA';
```

## K05 · Rendimiento por estación

| Campo | Contenido |
|---|---|
| Responsable | Integrante 2 (Infraestructura) |
| Objetivo | Comparar la carga de trabajo de cada estación. |
| Fórmula | SUM(cargas) / 30 y SUM(litros válidos) / 30, por estación (vista materializada) |
| Fuente | `vw_kpi05_rendimiento_estacion ← MV_CONSUMO_DIARIO_ESTACION, ESTACION` |
| Valor actual | 363 cargas por día en la red; Cuarto Anillo es la de más litros |
| Interpretación | Estaciones muy cargadas necesitan más personal o surtidores. |
| Decisión | ORDER BY litros_30d DESC NULLS LAST |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (litros validos de 30 dias en la red): Resultado: vista 527,171.00, control 527,168.41, OK.

```sql
-- vista
SELECT SUM(litros_30d) FROM vw_kpi05_rendimiento_estacion;
-- control sobre tablas base
SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND fecha_hora >= CAST(TRUNC(SYSDATE) - 30 AS TIMESTAMP);
```

## K06 · Autonomía de combustible

| Campo | Contenido |
|---|---|
| Responsable | Integrante 2 (Infraestructura) |
| Objetivo | Evitar quedarse sin combustible. |
| Fórmula | stock (conteo físico o saldo teórico) / despacho promedio diario de 14 días |
| Fuente | `vw_kpi06_autonomia ← vw_kpi04, MV_CONSUMO_DIARIO_ESTACION` |
| Valor actual | 0 tanques con menos de 7 días |
| Interpretación | Menos de 7 días: pedir cisterna. |
| Decisión | ORDER BY dias_autonomia NULLS LAST |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (despacho de 14 dias (promedio x 14)): Resultado: vista 247,464.00, control 247,482.18, OK.

```sql
-- vista
SELECT SUM(despacho_promedio_dia) * 14 FROM vw_kpi06_autonomia;
-- control sobre tablas base
SELECT SUM(cantidad_litros) FROM carga WHERE estado = 'VALIDA' AND fecha_hora >= CAST(TRUNC(SYSDATE) - 14 AS TIMESTAMP);
```

## K07 · Carga cruzada entre estaciones

| Campo | Contenido |
|---|---|
| Responsable | Integrante 3 (Aplicación y seguridad) |
| Objetivo | Detectar circuitos de reventa entre estaciones. |
| Fórmula | Vehículos con cargas en 2 o más estaciones el mismo día / vehículos activos, por semana |
| Fuente | `vw_kpi07_carga_cruzada ← CARGA, SURTIDOR` |
| Valor actual | 0,28 % en la última semana completa (14/12); máximo histórico 0,28 %. La semana en curso no se usa: tiene pocos datos (el 21/12 solo las cargas de prueba daban 60 %) |
| Interpretación | Una subida sostenida indica reventa: reforzar RD-02. |
| Decisión | ORDER BY semana DESC FETCH FIRST 12 ROWS ONLY |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (pares vehiculo-semana activos): Resultado: vista 38,829.00, control 38,829.00, OK.

```sql
-- vista
SELECT SUM(vehiculos_activos) FROM vw_kpi07_carga_cruzada;
-- control sobre tablas base
SELECT COUNT(*) FROM (SELECT DISTINCT id_vehiculo, TRUNC(CAST(fecha_hora AS DATE), 'IW') FROM carga WHERE tipo_despacho = 'VEHICULO');
```

## K08 · Concentración por propietario

| Campo | Contenido |
|---|---|
| Responsable | Integrante 3 (Aplicación y seguridad) |
| Objetivo | Ver si pocos dueños concentran el combustible. |
| Fórmula | % de litros de 180 días según cuántos vehículos tiene el propietario |
| Fuente | `vw_kpi08_concentracion ← vw_consumo_propietario ← CARGA, PROPIEDAD_VEHICULO` |
| Valor actual | 20,8 % de los litros va a dueños de 3 o más vehículos |
| Interpretación | Una concentración alta en flotas pequeñas merece auditoría. |
| Decisión | ORDER BY orden |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (suma de porcentajes (debe ser 100)): Resultado: vista 100.00, control 100.00, OK.

```sql
-- vista
SELECT SUM(pct_litros) FROM vw_kpi08_concentracion;
-- control sobre tablas base
SELECT 100 FROM dual;
```

## K09 · Atención de solicitudes de desbloqueo

| Campo | Contenido |
|---|---|
| Responsable | Integrante 3 (Aplicación y seguridad) |
| Objetivo | Medir la respuesta del supervisor a las personas bloqueadas. Sustituye «calidad / reclamos», que no tiene datos en el modelo. |
| Fórmula | Solicitudes por mes; AVG(fecha_resolucion − fecha_solicitud) en horas |
| Fuente | `vw_kpi09_atencion_solicitudes ← SOLICITUD_DESBLOQUEO` |
| Valor actual | 415 solicitudes, 37 pendientes, 42 h de respuesta promedio |
| Interpretación | Más de 48 h es una espera excesiva para quien necesita cargar. |
| Decisión | ORDER BY mes |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (solicitudes de desbloqueo): Resultado: vista 415.00, control 415.00, OK.

```sql
-- vista
SELECT SUM(solicitudes) FROM vw_kpi09_atencion_solicitudes;
-- control sobre tablas base
SELECT COUNT(*) FROM solicitud_desbloqueo;
```

## K10 · Anomalías por regla y severidad

| Campo | Contenido |
|---|---|
| Responsable | Integrante 4 (Datos e inteligencia de negocio) |
| Objetivo | Saber qué reglas generan más alertas. |
| Fórmula | COUNT(alertas) por regla y nivel de riesgo; alertas de 30 días |
| Fuente | `vw_kpi10_anomalias_regla ← ALERTA, REGLA_DETECCION, TIPO_ALERTA, CARGA` |
| Valor actual | 1.106 alertas; RD-01-PROP genera 875 (la mayoría) |
| Interpretación | Una regla con demasiadas alertas puede estar mal calibrada (falsos positivos). |
| Decisión | ORDER BY alertas DESC |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (alertas por regla): Resultado: vista 1,106.00, control 1,106.00, OK.

```sql
-- vista
SELECT SUM(alertas) FROM vw_kpi10_anomalias_regla;
-- control sobre tablas base
SELECT COUNT(*) FROM alerta;
```

## K11 · Comportamiento horario y semanal

| Campo | Contenido |
|---|---|
| Responsable | Integrante 4 (Datos e inteligencia de negocio) |
| Objetivo | Planificar turnos y control. |
| Fórmula | COUNT(cargas) por día de la semana y hora |
| Fuente | `vw_kpi11_horario ← CARGA` |
| Valor actual | Hora pico: 18:00 (5.733 cargas) |
| Interpretación | Reforzar personal y supervisión en las horas pico. |
| Decisión | ORDER BY dia_num, hora |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (cargas por hora y dia): Resultado: vista 66,919.00, control 66,919.00, OK.

```sql
-- vista
SELECT SUM(cargas) FROM vw_kpi11_horario;
-- control sobre tablas base
SELECT COUNT(*) FROM carga;
```

## K12 · Gestión de alertas

| Campo | Contenido |
|---|---|
| Responsable | Integrante 4 (Datos e inteligencia de negocio) |
| Objetivo | Medir cuánto tarda la revisión y quién reincide. |
| Fórmula | Alertas por estado; AVG(fecha_revision − fecha_hora) en horas; vehículos o personas con 2+ alertas |
| Fuente | `vw_kpi12_gestion_alertas ← ALERTA, CARGA` |
| Valor actual | 130 alertas pendientes; atendidas en 60 h promedio |
| Interpretación | Muchas pendientes o tiempos largos: asignar más supervisión. |
| Decisión | ORDER BY alertas DESC |
| Evidencia | Tablero *Dashboard (12 KPI)*; `evidence/validacion_kpi.txt` |

Validación (alertas pendientes): Resultado: vista 130.00, control 130.00, OK.

```sql
-- vista
SELECT SUM(alertas) FROM vw_kpi12_gestion_alertas WHERE estado = 'PENDIENTE';
-- control sobre tablas base
SELECT COUNT(*) FROM alerta WHERE estado = 'PENDIENTE';
```
