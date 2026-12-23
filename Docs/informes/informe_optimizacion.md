# TRAZIA - Informe de optimización

| Dato | Valor |
|---|---|
| Proyecto | TRAZIA - Trazabilidad Inteligente de Abastecimientos |
| Documento | Optimización: plan antes y después, costo, tiempo y espacio |
| Versión | 3.0 |
| Fecha de medición | 21/12/2026, instalación limpia, tabla CARGA con 66.920 filas |
| Responsable | Integrante 2 (Infraestructura) con Integrante 1 (Base de datos) |
| Evidencia | `evidence/pruebas_bd.txt`, sección 7 (la prueba borra el índice, mide, lo vuelve a crear y mide otra vez) |

## Historial de cambios

| Versión | Fecha | Cambio |
|---|---|---|
| 2.0 | 16/12/2026 | Medición del índice y de la vista materializada en test_bd |
| 3.0 | 21/12/2026 | Informe formal: plan, costo, espacio del índice, alternativas y riesgos |

## Contenido

1. Problema · 2. Caso 1: índice por fecha · 3. Caso 2: vista materializada · 4. Otros índices · 5. Costos y riesgos · 6. Cómo repetir la medición

## 1. Problema

La pantalla de inicio de cada usuario muestra las cargas y los litros de hoy en la red. Esa consulta se
ejecuta en **cada visita**:

```sql
SELECT COUNT(*), NVL(SUM(cantidad_litros), 0) FROM carga
 WHERE fecha_hora >= CAST(TRUNC(SYSDATE) - 1 AS TIMESTAMP);
```

Sin índice, Oracle lee la tabla completa (66.920 filas, 7 MB) para devolver unas 700.

## 2. Caso 1: índice `idx_carga_fecha`

```sql
CREATE INDEX idx_carga_fecha ON carga (fecha_hora) TABLESPACE TBS_TRAZIA_IDX;
```

| Medida | Sin índice | Con índice |
|---|---|---|
| Plan | `TABLE ACCESS FULL CARGA` | `INDEX RANGE SCAN IDX_CARGA_FECHA` + `TABLE ACCESS BY INDEX ROWID BATCHED` |
| Costo del optimizador | 242 | 13 |
| Filas estimadas | 709 | 726 |
| Tiempo promedio (200 ejecuciones) | 2,381 ms | 0,239 ms |
| Mejora | | **10 veces más rápido**, 95 % menos costo |

Plan sin índice:

```
| Id  | Operation          | Name  | Rows  | Cost (%CPU)|
|   0 | SELECT STATEMENT   |       |     1 |   242   (2)|
|   1 |  SORT AGGREGATE    |       |     1 |            |
|   2 |   TABLE ACCESS FULL| CARGA |   709 |   242   (2)|
```

Plan con índice:

```
| Id  | Operation                            | Name            | Rows  | Cost (%CPU)|
|   0 | SELECT STATEMENT                     |                 |     1 |    13   (0)|
|   1 |  SORT AGGREGATE                      |                 |     1 |            |
|   2 |   TABLE ACCESS BY INDEX ROWID BATCHED| CARGA           |   726 |    13   (0)|
|   3 |    INDEX RANGE SCAN                  | IDX_CARGA_FECHA |   726 |     3   (0)|
```

**Espacio del índice:** 2 MB (256 bloques; 178 bloques hoja, altura 1, 55.832 claves distintas). La tabla
ocupa 7 MB, así que el índice agrega cerca del 29 % del tamaño de la tabla.

## 3. Caso 2: vista materializada `mv_consumo_diario_estacion`

Los KPI 04, 05 y 06 y el tablero resumen cargas y litros por estación y día. Calcularlo cada vez desde
CARGA es caro; la vista materializada guarda el resumen (8.829 filas, 0,5 MB más su índice de 0,56 MB).

| Consulta (30 días, por estación) | Tiempo promedio (30 ejecuciones) |
|---|---|
| Directo sobre CARGA + SURTIDOR | 8,85 ms |
| Sobre la vista materializada | 0,87 ms |
| Mejora | **10 veces más rápido** |

Costo: los datos de la vista se atrasan hasta su próximo refresco (cada noche con el job
`TRAZIA_PROCESO_NOCTURNO`, o a pedido con `pr_refrescar_resumen`). `tests/validar_kpi.py` la refresca y
comprueba que coincide con las tablas base.

## 4. Otros índices del modelo

| Índice | Para qué |
|---|---|
| `idx_carga_vehiculo_fecha (id_vehiculo, fecha_hora)` | Reglas RD-01 a RD-06: cargas del vehículo en las últimas 24 h |
| `idx_carga_persona_fecha (id_persona, fecha_hora)` | RD-07 y RD-08: bidones de la persona en 24 h |
| `idx_carga_surtidor_fecha (id_surtidor, fecha_hora)` | Cargas por estación |
| `idx_alerta_estado_fecha (estado, fecha_hora)` | Bandeja de alertas pendientes del supervisor |
| `idx_historial_tabla_reg (tabla_afectada, id_registro, fecha_hora)` | Historial de un registro |

Cada índice de CARGA ocupa unos 2 MB. La lista completa, con columnas y tablespace, está en
`docs/modelos/modelo_fisico.md` (generado desde Oracle).

## 5. Costos y riesgos

- Cada índice hace un poco más lento cada INSERT en CARGA (Oracle debe actualizarlo). Con 5 índices en
  CARGA, el registro de una carga sigue siendo instantáneo para el usuario.
- Los tiempos se midieron en el entorno de pruebas (contenedor en una VM de la nube con pocos núcleos). En
  otra máquina los milisegundos cambian; la **relación** entre antes y después y el **plan** son lo que
  se debe comparar.
- En una sesión anterior se quitó un índice redundante sobre `carga(fecha_hora)` que duplicaba a este.

## 6. Cómo repetir la medición

```
python tests/test_bd.py
```

La sección 7 borra `idx_carga_fecha`, mide, lo vuelve a crear, recoge estadísticas y mide otra vez. Para
ver el plan a mano (como SYSTEM):

```sql
EXPLAIN PLAN SET STATEMENT_ID = 'demo' FOR
SELECT COUNT(*), NVL(SUM(cantidad_litros), 0) FROM trazia_owner.carga
 WHERE fecha_hora >= CAST(TRUNC(SYSDATE) - 1 AS TIMESTAMP);
SELECT * FROM TABLE(DBMS_XPLAN.DISPLAY(NULL, 'demo', 'BASIC +COST +ROWS'));
```
