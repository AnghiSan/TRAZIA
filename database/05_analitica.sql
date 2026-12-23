-- ============================================================================
-- FASE 5: ANALITICA DE TRAZIA
--   Funciones, procedimientos, vista por propietario, vista materializada y
--   las 12 vistas de indicadores (KPI) del tablero, 3 por integrante.
-- Se ejecuta conectado como TRAZIA_OWNER.
-- ============================================================================
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN

-- ----------------------------------------------------------------------------
-- 1. FUNCIONES
-- ----------------------------------------------------------------------------

-- Litros realmente despachados (cargas VALIDAS) a un vehiculo entre dos fechas
CREATE OR REPLACE FUNCTION fn_consumo_acumulado (
    p_id_vehiculo NUMBER,
    p_desde       DATE,
    p_hasta       DATE DEFAULT SYSDATE
) RETURN NUMBER IS
    v NUMBER;
BEGIN
    SELECT NVL(SUM(cantidad_litros), 0) INTO v
      FROM carga
     WHERE id_vehiculo = p_id_vehiculo
       AND estado = 'VALIDA'
       AND fecha_hora >= CAST(p_desde AS TIMESTAMP)
       AND fecha_hora <  CAST(p_hasta AS TIMESTAMP);
    RETURN v;
END;
/

-- Litros esperados para el vehiculo en el periodo (consumo promedio diario de su tipo x dias)
CREATE OR REPLACE FUNCTION fn_consumo_esperado (
    p_id_vehiculo NUMBER,
    p_desde       DATE,
    p_hasta       DATE DEFAULT SYSDATE
) RETURN NUMBER IS
    v NUMBER;
BEGIN
    SELECT tv.consumo_prom_diario * GREATEST(p_hasta - p_desde, 0) INTO v
      FROM vehiculo v JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
     WHERE v.id_vehiculo = p_id_vehiculo;
    RETURN ROUND(v, 2);
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END;
/

-- Diferencia porcentual entre lo real y lo esperado (+50 = consumio 50% mas de lo esperado)
CREATE OR REPLACE FUNCTION fn_diferencia_esperado_real (
    p_id_vehiculo NUMBER,
    p_dias        NUMBER DEFAULT 30
) RETURN NUMBER IS
    v_esperado NUMBER := fn_consumo_esperado(p_id_vehiculo, TRUNC(SYSDATE) - p_dias, TRUNC(SYSDATE));
    v_real     NUMBER := fn_consumo_acumulado(p_id_vehiculo, TRUNC(SYSDATE) - p_dias, TRUNC(SYSDATE));
BEGIN
    IF NVL(v_esperado, 0) = 0 THEN
        RETURN NULL;
    END IF;
    RETURN ROUND((v_real - v_esperado) / v_esperado * 100, 2);
END;
/

-- Clasificacion de una alerta: CRITICA, ALTA, MEDIA o BAJA.
-- Combina el riesgo del tipo de alerta, cuanto supero el umbral y si el vehiculo/persona reincide.
CREATE OR REPLACE FUNCTION fn_clasificar_alerta (p_id_alerta NUMBER) RETURN VARCHAR2 IS
    v_riesgo   tipo_alerta.nivel_riesgo%TYPE;
    v_det      NUMBER;
    v_umb      NUMBER;
    v_veh      NUMBER;
    v_per      NUMBER;
    v_fecha    TIMESTAMP;
    v_previas  NUMBER;
    v_puntos   NUMBER;
BEGIN
    SELECT ta.nivel_riesgo, a.valor_detectado, a.valor_umbral, c.id_vehiculo, c.id_persona, a.fecha_hora
      INTO v_riesgo, v_det, v_umb, v_veh, v_per, v_fecha
      FROM alerta a
      JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
      JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
      JOIN carga c ON c.id_carga = a.id_carga
     WHERE a.id_alerta = p_id_alerta;

    v_puntos := CASE v_riesgo WHEN 'CRITICO' THEN 4 WHEN 'ALTO' THEN 3 WHEN 'MEDIO' THEN 2 ELSE 1 END;
    -- exceso sobre el umbral
    IF v_umb > 0 AND v_det >= v_umb * 2 THEN
        v_puntos := v_puntos + 2;
    ELSIF v_umb > 0 AND v_det >= v_umb * 1.3 THEN
        v_puntos := v_puntos + 1;
    END IF;
    -- reincidencia en los 90 dias anteriores
    SELECT COUNT(*) INTO v_previas
      FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
     WHERE a.id_alerta <> p_id_alerta
       AND a.fecha_hora BETWEEN v_fecha - INTERVAL '90' DAY AND v_fecha
       AND (c.id_vehiculo = v_veh OR (v_veh IS NULL AND c.id_persona = v_per));
    IF v_previas >= 2 THEN
        v_puntos := v_puntos + 2;
    ELSIF v_previas = 1 THEN
        v_puntos := v_puntos + 1;
    END IF;

    RETURN CASE WHEN v_puntos >= 6 THEN 'CRITICA'
                WHEN v_puntos >= 4 THEN 'ALTA'
                WHEN v_puntos >= 3 THEN 'MEDIA'
                ELSE 'BAJA' END;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END;
/

-- ----------------------------------------------------------------------------
-- 2. PROCEDIMIENTOS
-- ----------------------------------------------------------------------------

-- Analisis del historial: por vehiculo, cargas, litros, esperado, desviacion y alertas del periodo.
-- p_min_desviacion filtra los que se desvian al menos ese % (NULL = todos).
CREATE OR REPLACE PROCEDURE pr_analizar_historial (
    p_dias           IN  NUMBER DEFAULT 90,
    p_min_desviacion IN  NUMBER DEFAULT NULL,
    o_resultado      OUT SYS_REFCURSOR
) IS
    v_desde DATE := TRUNC(SYSDATE) - p_dias;
BEGIN
    OPEN o_resultado FOR
        SELECT * FROM (
            SELECT v.placa, tv.nombre AS tipo, v.cilindrada,
                   COUNT(c.id_carga) AS cargas,
                   NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0) AS litros_reales,
                   ROUND(tv.consumo_prom_diario * p_dias, 2) AS litros_esperados,
                   ROUND((NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0)
                          - tv.consumo_prom_diario * p_dias) / (tv.consumo_prom_diario * p_dias) * 100, 1) AS desviacion_pct,
                   SUM(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 ELSE 0 END) AS cargas_bloqueadas,
                   COUNT(DISTINCT s.id_estacion) AS estaciones_usadas,
                   (SELECT COUNT(*) FROM alerta a JOIN carga c2 ON c2.id_carga = a.id_carga
                     WHERE c2.id_vehiculo = v.id_vehiculo AND a.fecha_hora >= v_desde) AS alertas
              FROM vehiculo v
              JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
              LEFT JOIN carga c ON c.id_vehiculo = v.id_vehiculo AND c.fecha_hora >= v_desde
              LEFT JOIN surtidor s ON s.id_surtidor = c.id_surtidor
             GROUP BY v.id_vehiculo, v.placa, tv.nombre, v.cilindrada, tv.consumo_prom_diario)
         WHERE p_min_desviacion IS NULL OR desviacion_pct >= p_min_desviacion
         ORDER BY desviacion_pct DESC;
END;
/

-- Regla RD-09 por lotes: vehiculos cuyo consumo de los ultimos N dias supera el umbral (% de lo esperado).
-- Genera la alerta sobre la ultima carga VALIDA del vehiculo y, como toda alerta de TRAZIA, bloquea el vehiculo.
-- La carga ya fue despachada, por eso queda VALIDA (no se puede "desdespachar").
CREATE OR REPLACE PROCEDURE pr_generar_alertas_exceso (
    p_hasta     IN  DATE DEFAULT SYSDATE,
    o_generadas OUT NUMBER
) IS
    r_regla regla_deteccion%ROWTYPE;
    v_dias  NUMBER;
BEGIN
    o_generadas := 0;
    BEGIN
        SELECT * INTO r_regla FROM regla_deteccion WHERE codigo = 'RD-09' AND activa = 'S';
    EXCEPTION
        WHEN NO_DATA_FOUND THEN RETURN;   -- regla desactivada
    END;
    v_dias := r_regla.ventana_horas / 24;

    FOR x IN (
        SELECT v.id_vehiculo, v.placa, ult.id_carga, ult.fecha_hora, ult.litros_periodo,
               tv.consumo_prom_diario * v_dias AS esperado
          FROM vehiculo v
          JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
          JOIN (SELECT id_vehiculo,
                       MAX(id_carga) KEEP (DENSE_RANK LAST ORDER BY fecha_hora) AS id_carga,
                       MAX(fecha_hora) AS fecha_hora,
                       SUM(cantidad_litros) AS litros_periodo
                  FROM carga
                 WHERE estado = 'VALIDA' AND tipo_despacho = 'VEHICULO'
                   AND fecha_hora >= CAST(p_hasta - v_dias AS TIMESTAMP)
                   AND fecha_hora <  CAST(p_hasta AS TIMESTAMP)
                 GROUP BY id_vehiculo) ult ON ult.id_vehiculo = v.id_vehiculo
         WHERE ult.litros_periodo > tv.consumo_prom_diario * v_dias * r_regla.valor_umbral / 100
           AND NOT EXISTS (SELECT 1 FROM alerta a WHERE a.id_carga = ult.id_carga AND a.id_regla = r_regla.id_regla)
           -- no repetir si ya tuvo una RD-09 en la ventana
           AND NOT EXISTS (SELECT 1 FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
                            WHERE a.id_regla = r_regla.id_regla AND c.id_vehiculo = v.id_vehiculo
                              AND a.fecha_hora >= CAST(p_hasta - v_dias AS TIMESTAMP))
    ) LOOP
        INSERT INTO alerta (id_carga, id_regla, fecha_hora, valor_detectado, valor_umbral, detalle)
        VALUES (x.id_carga, r_regla.id_regla, x.fecha_hora,
                ROUND(x.litros_periodo / x.esperado * 100, 2), r_regla.valor_umbral,
                'Regla RD-09 (' || r_regla.nombre || '): ' || x.litros_periodo || ' L en ' || v_dias ||
                ' dias, se esperaban ' || ROUND(x.esperado) || ' L');
        pkg_contexto.g_motor := TRUE;
        pkg_contexto.g_fecha_evento := x.fecha_hora;
        UPDATE vehiculo SET estado = 'BLOQUEADO',
               motivo_bloqueo = 'RD-09: consumo de ' || v_dias || ' dias sobre el ' || r_regla.valor_umbral || '% esperado'
         WHERE id_vehiculo = x.id_vehiculo AND estado = 'ACTIVO';
        pkg_contexto.g_motor := FALSE;
        pkg_contexto.g_fecha_evento := NULL;
        o_generadas := o_generadas + 1;
    END LOOP;
EXCEPTION
    WHEN OTHERS THEN
        pkg_contexto.g_motor := FALSE;
        pkg_contexto.g_fecha_evento := NULL;
        RAISE;
END;
/

-- Reporte estadistico por estacion y combustible: cargas, litros, promedio, desviacion estandar,
-- mediana, percentil 95, cargas bloqueadas y alertas.
CREATE OR REPLACE PROCEDURE pr_reporte_estadistico (
    p_desde     IN  DATE,
    p_hasta     IN  DATE,
    o_resultado OUT SYS_REFCURSOR
) IS
BEGIN
    OPEN o_resultado FOR
        SELECT e.nombre AS estacion, cb.nombre AS combustible,
               COUNT(*) AS cargas,
               SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros ELSE 0 END) AS litros_despachados,
               ROUND(AVG(c.cantidad_litros), 2) AS promedio_litros,
               ROUND(STDDEV(c.cantidad_litros), 2) AS desv_estandar,
               ROUND(MEDIAN(c.cantidad_litros), 2) AS mediana,
               ROUND(PERCENTILE_CONT(0.95) WITHIN GROUP (ORDER BY c.cantidad_litros), 2) AS percentil_95,
               SUM(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 ELSE 0 END) AS bloqueadas,
               ROUND(SUM(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 ELSE 0 END) / COUNT(*) * 100, 2) AS pct_bloqueadas,
               COUNT(DISTINCT c.id_vehiculo) AS vehiculos
          FROM carga c
          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
          JOIN estacion e ON e.id_estacion = s.id_estacion
          JOIN combustible cb ON cb.id_combustible = s.id_combustible
         WHERE c.fecha_hora >= CAST(p_desde AS TIMESTAMP)
           AND c.fecha_hora <  CAST(p_hasta AS TIMESTAMP)
         GROUP BY e.nombre, cb.nombre
         ORDER BY e.nombre, cb.nombre;
END;
/

-- ----------------------------------------------------------------------------
-- 3. VISTA DE CONSUMO POR PROPIETARIO (CI enmascarado: la puede ver auditoria)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_consumo_propietario AS
SELECT p.id_persona,
       SUBSTR(p.ci, 1, 2) || '****' || SUBSTR(p.ci, -2) AS ci_enmascarado,
       p.nombres || ' ' || SUBSTR(p.apellido_paterno, 1, 1) || '.' AS propietario,
       COUNT(DISTINCT pv.id_vehiculo) AS vehiculos,
       COUNT(c.id_carga) AS cargas_180d,
       NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0) AS litros_180d,
       NVL(SUM(CASE WHEN c.estado = 'VALIDA' AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '30' DAY
                    THEN c.cantidad_litros END), 0) AS litros_30d,
       SUM(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 ELSE 0 END) AS cargas_bloqueadas
  FROM persona p
  JOIN propiedad_vehiculo pv ON pv.id_persona = p.id_persona AND pv.fecha_fin IS NULL
  LEFT JOIN carga c ON c.id_vehiculo = pv.id_vehiculo AND c.fecha_hora >= SYSTIMESTAMP - INTERVAL '180' DAY(3)
 GROUP BY p.id_persona, p.ci, p.nombres, p.apellido_paterno;

-- ----------------------------------------------------------------------------
-- 4. VISTA MATERIALIZADA: CONSUMO DIARIO POR ESTACION Y COMBUSTIBLE
-- Justificacion: el tablero y los reportes suman decenas de miles de cargas en
-- cada consulta. La vista materializada guarda el resumen diario (un renglon por
-- dia, estacion y combustible, unas 11 000 filas para 6 meses) y se refresca a
-- pedido (pr_refrescar_resumen) despues de cada carga masiva o una vez al dia.
-- ----------------------------------------------------------------------------
CREATE MATERIALIZED VIEW mv_consumo_diario_estacion
    TABLESPACE TBS_TRAZIA_DATA
    BUILD IMMEDIATE
    REFRESH COMPLETE ON DEMAND
AS
SELECT TRUNC(CAST(c.fecha_hora AS DATE)) AS dia,
       s.id_estacion,
       s.id_combustible,
       COUNT(*) AS cargas,
       SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros ELSE 0 END) AS litros_validos,
       SUM(CASE WHEN c.estado = 'BLOQUEADA' THEN 1 ELSE 0 END) AS cargas_bloqueadas,
       SUM(CASE WHEN c.tipo_despacho = 'BIDON' THEN 1 ELSE 0 END) AS cargas_bidon,
       COUNT(DISTINCT c.id_vehiculo) AS vehiculos,
       SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros * sc.monto_subvencion ELSE 0 END) AS monto_subvencion_bs
  FROM carga c
  JOIN surtidor s ON s.id_surtidor = c.id_surtidor
  JOIN subvencion_combustible sc ON sc.id_subvencion = c.id_subvencion
 GROUP BY TRUNC(CAST(c.fecha_hora AS DATE)), s.id_estacion, s.id_combustible;

CREATE INDEX idx_mv_consumo_dia ON mv_consumo_diario_estacion (dia, id_estacion) TABLESPACE TBS_TRAZIA_IDX;

CREATE OR REPLACE PROCEDURE pr_refrescar_resumen IS
BEGIN
    DBMS_MVIEW.REFRESH('MV_CONSUMO_DIARIO_ESTACION', 'C', atomic_refresh => FALSE);
END;
/

-- Proceso nocturno: regla RD-09 por lotes y resumen materializado al dia (1:00 a.m.)
CREATE OR REPLACE PROCEDURE pr_proceso_nocturno IS
    v_n NUMBER;
BEGIN
    pr_generar_alertas_exceso(TRUNC(SYSDATE), v_n);
    COMMIT;
    pr_refrescar_resumen;
END;
/

BEGIN
    DBMS_SCHEDULER.CREATE_JOB(
        job_name        => 'TRAZIA_PROCESO_NOCTURNO',
        job_type        => 'STORED_PROCEDURE',
        job_action      => 'PR_PROCESO_NOCTURNO',
        repeat_interval => 'FREQ=DAILY;BYHOUR=1;BYMINUTE=0;BYSECOND=0',
        enabled         => TRUE,
        comments        => 'TRAZIA: regla RD-09 y refresco de mv_consumo_diario_estacion');
END;
/

-- ----------------------------------------------------------------------------
-- 5. LAS 12 VISTAS DE INDICADORES (KPI)
-- ----------------------------------------------------------------------------

-- INTEGRANTE 1 (Base de datos Oracle) ------------------------------------------

-- KPI 01 Consumo esperado vs real por tipo de vehiculo (ultimos 30 dias)
CREATE OR REPLACE VIEW vw_kpi01_esperado_real AS
SELECT tv.nombre AS tipo_vehiculo,
       COUNT(*) AS vehiculos,
       ROUND(SUM(x.litros_reales)) AS litros_reales,
       ROUND(SUM(tv.consumo_prom_diario * 30)) AS litros_esperados,
       ROUND(SUM(x.litros_reales) / NULLIF(SUM(tv.consumo_prom_diario * 30), 0) * 100, 1) AS pct_real_vs_esperado,
       SUM(CASE WHEN x.litros_reales > tv.consumo_prom_diario * 30 * 1.5 THEN 1 ELSE 0 END) AS vehiculos_sobre_150pct
  FROM (SELECT v.id_vehiculo, v.id_tipo_vehiculo,
               NVL(SUM(CASE WHEN c.estado = 'VALIDA' THEN c.cantidad_litros END), 0) AS litros_reales
          FROM vehiculo v
          JOIN carga c ON c.id_vehiculo = v.id_vehiculo
                      AND c.fecha_hora >= CAST(TRUNC(SYSDATE) - 30 AS TIMESTAMP)
         GROUP BY v.id_vehiculo, v.id_tipo_vehiculo) x
  JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = x.id_tipo_vehiculo
 GROUP BY tv.nombre;

-- KPI 02 Vehiculos que intentaron cargar mas de 2 veces su tanque en 24 horas
CREATE OR REPLACE VIEW vw_kpi02_doble_tanque AS
SELECT tv.nombre AS tipo_vehiculo,
       COUNT(DISTINCT v.id_vehiculo) AS vehiculos_con_cargas,
       COUNT(DISTINCT CASE WHEN w.litros_24h > 2 * v.capacidad_tanque THEN v.id_vehiculo END) AS vehiculos_doble_tanque,
       ROUND(COUNT(DISTINCT CASE WHEN w.litros_24h > 2 * v.capacidad_tanque THEN v.id_vehiculo END)
             / NULLIF(COUNT(DISTINCT v.id_vehiculo), 0) * 100, 2) AS pct_vehiculos,
       ROUND(MAX(w.litros_24h / v.capacidad_tanque), 2) AS max_veces_tanque
  FROM (SELECT id_vehiculo,
               SUM(cantidad_litros) OVER (PARTITION BY id_vehiculo ORDER BY fecha_hora
                                          RANGE BETWEEN INTERVAL '1' DAY PRECEDING AND CURRENT ROW) AS litros_24h
          FROM carga
         WHERE tipo_despacho = 'VEHICULO' AND estado IN ('VALIDA', 'BLOQUEADA')) w
  JOIN vehiculo v ON v.id_vehiculo = w.id_vehiculo
  JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
 GROUP BY tv.nombre;

-- KPI 03 Consumo segun cilindrada (litros promedio por vehiculo y por mes)
CREATE OR REPLACE VIEW vw_kpi03_consumo_cilindrada AS
SELECT rango_cilindrada, orden,
       COUNT(DISTINCT id_vehiculo) AS vehiculos,
       ROUND(AVG(cantidad_litros), 1) AS litros_por_carga,
       ROUND(SUM(cantidad_litros) / NULLIF(COUNT(DISTINCT id_vehiculo), 0)
             / GREATEST(MONTHS_BETWEEN(SYSDATE, MIN(CAST(fecha_hora AS DATE))), 1), 1) AS litros_vehiculo_mes
  FROM (SELECT c.id_vehiculo, c.cantidad_litros, c.fecha_hora,
               CASE WHEN v.cilindrada <= 250  THEN 'Hasta 250 cc'
                    WHEN v.cilindrada <= 1500 THEN '251 a 1500 cc'
                    WHEN v.cilindrada <= 2000 THEN '1501 a 2000 cc'
                    WHEN v.cilindrada <= 3000 THEN '2001 a 3000 cc'
                    ELSE 'Mas de 3000 cc' END AS rango_cilindrada,
               CASE WHEN v.cilindrada <= 250  THEN 1
                    WHEN v.cilindrada <= 1500 THEN 2
                    WHEN v.cilindrada <= 2000 THEN 3
                    WHEN v.cilindrada <= 3000 THEN 4
                    ELSE 5 END AS orden
          FROM carga c JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
         WHERE c.estado = 'VALIDA')
 GROUP BY rango_cilindrada, orden;

-- INTEGRANTE 2 (Infraestructura) -------------------------------------------------

-- KPI 04 Balance volumetrico: ingresos - despachos vs ultimo conteo fisico
CREATE OR REPLACE VIEW vw_kpi04_balance_volumetrico AS
SELECT b.id_estacion, b.estacion, b.combustible,
       b.litros_ingresados, b.litros_despachados, b.saldo_teorico_litros,
       cf.cantidad_litros AS conteo_fisico,
       cf.cantidad_litros - b.saldo_teorico_litros AS diferencia_litros,
       ROUND((cf.cantidad_litros - b.saldo_teorico_litros) / NULLIF(b.litros_despachados, 0) * 100, 2) AS diferencia_pct_despacho
  FROM (SELECT e.id_estacion, e.nombre AS estacion, cb.id_combustible, cb.nombre AS combustible,
               NVL(rec.total, 0) AS litros_ingresados, NVL(desp.total, 0) AS litros_despachados,
               NVL(rec.total, 0) - NVL(desp.total, 0) AS saldo_teorico_litros
          FROM estacion e CROSS JOIN combustible cb
          LEFT JOIN (SELECT id_estacion, id_combustible, SUM(cantidad_litros) AS total
                       FROM recepcion_combustible WHERE tipo_registro IN ('SALDO_INICIAL', 'RECEPCION')
                      GROUP BY id_estacion, id_combustible) rec
                 ON rec.id_estacion = e.id_estacion AND rec.id_combustible = cb.id_combustible
          LEFT JOIN (SELECT id_estacion, id_combustible, SUM(litros_validos) AS total
                       FROM mv_consumo_diario_estacion GROUP BY id_estacion, id_combustible) desp
                 ON desp.id_estacion = e.id_estacion AND desp.id_combustible = cb.id_combustible
         WHERE rec.total IS NOT NULL OR desp.total IS NOT NULL) b
  LEFT JOIN (SELECT id_estacion, id_combustible,
                    MAX(cantidad_litros) KEEP (DENSE_RANK LAST ORDER BY fecha_hora) AS cantidad_litros
               FROM recepcion_combustible WHERE tipo_registro = 'CONTEO_FISICO'
              GROUP BY id_estacion, id_combustible) cf
         ON cf.id_estacion = b.id_estacion AND cf.id_combustible = b.id_combustible;

-- KPI 05 Rendimiento por estacion (ultimos 30 dias, desde la vista materializada)
CREATE OR REPLACE VIEW vw_kpi05_rendimiento_estacion AS
SELECT e.id_estacion, e.nombre AS estacion, m.nombre AS municipio,
       SUM(r.cargas) AS cargas_30d,
       ROUND(SUM(r.cargas) / 30, 1) AS cargas_por_dia,
       ROUND(SUM(r.litros_validos)) AS litros_30d,
       ROUND(SUM(r.litros_validos) / 30) AS litros_por_dia,
       ROUND(SUM(r.cargas_bloqueadas) / NULLIF(SUM(r.cargas), 0) * 100, 2) AS pct_bloqueadas,
       ROUND(SUM(r.monto_subvencion_bs)) AS subvencion_bs_30d
  FROM estacion e
  JOIN municipio m ON m.id_municipio = e.id_municipio
  LEFT JOIN mv_consumo_diario_estacion r ON r.id_estacion = e.id_estacion AND r.dia >= TRUNC(SYSDATE) - 30
 GROUP BY e.id_estacion, e.nombre, m.nombre;

-- KPI 06 Autonomia: dias de stock que quedan con el ritmo de despacho de los ultimos 14 dias
CREATE OR REPLACE VIEW vw_kpi06_autonomia AS
SELECT b.id_estacion, b.estacion, b.combustible,
       NVL(b.conteo_fisico, b.saldo_teorico_litros) AS stock_litros,
       ROUND(r.litros_dia) AS despacho_promedio_dia,
       ROUND(NVL(b.conteo_fisico, b.saldo_teorico_litros) / NULLIF(r.litros_dia, 0), 1) AS dias_autonomia
  FROM vw_kpi04_balance_volumetrico b
  JOIN combustible cb ON cb.nombre = b.combustible
  LEFT JOIN (SELECT id_estacion, id_combustible, SUM(litros_validos) / 14 AS litros_dia
               FROM mv_consumo_diario_estacion WHERE dia >= TRUNC(SYSDATE) - 14
              GROUP BY id_estacion, id_combustible) r
         ON r.id_estacion = b.id_estacion AND r.id_combustible = cb.id_combustible;

-- INTEGRANTE 3 (Aplicacion y seguridad) -----------------------------------------

-- KPI 07 Carga cruzada entre estaciones: vehiculos que cargan en 2 o mas estaciones el mismo dia (por semana)
CREATE OR REPLACE VIEW vw_kpi07_carga_cruzada AS
SELECT TRUNC(dia, 'IW') AS semana,
       COUNT(DISTINCT id_vehiculo) AS vehiculos_activos,
       COUNT(DISTINCT CASE WHEN estaciones >= 2 THEN id_vehiculo END) AS vehiculos_2_estaciones,
       COUNT(DISTINCT CASE WHEN estaciones >= 3 THEN id_vehiculo END) AS vehiculos_3_o_mas,
       ROUND(COUNT(DISTINCT CASE WHEN estaciones >= 2 THEN id_vehiculo END)
             / NULLIF(COUNT(DISTINCT id_vehiculo), 0) * 100, 2) AS pct_cruzada
  FROM (SELECT c.id_vehiculo, TRUNC(CAST(c.fecha_hora AS DATE)) AS dia, COUNT(DISTINCT s.id_estacion) AS estaciones
          FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor
         WHERE c.tipo_despacho = 'VEHICULO'
         GROUP BY c.id_vehiculo, TRUNC(CAST(c.fecha_hora AS DATE)))
 GROUP BY TRUNC(dia, 'IW');

-- KPI 08 Concentracion por propietario: quienes tienen 3+ vehiculos y su parte del consumo
CREATE OR REPLACE VIEW vw_kpi08_concentracion AS
SELECT CASE WHEN vehiculos >= 5 THEN '5 o mas vehiculos'
            WHEN vehiculos >= 3 THEN '3 a 4 vehiculos'
            WHEN vehiculos = 2 THEN '2 vehiculos'
            ELSE '1 vehiculo' END AS grupo,
       MIN(vehiculos) AS orden,
       COUNT(*) AS propietarios,
       SUM(vehiculos) AS vehiculos,
       ROUND(SUM(litros_180d)) AS litros_180d,
       ROUND(SUM(litros_180d) / NULLIF(SUM(SUM(litros_180d)) OVER (), 0) * 100, 2) AS pct_litros,
       SUM(cargas_bloqueadas) AS cargas_bloqueadas
  FROM vw_consumo_propietario
 GROUP BY CASE WHEN vehiculos >= 5 THEN '5 o mas vehiculos'
               WHEN vehiculos >= 3 THEN '3 a 4 vehiculos'
               WHEN vehiculos = 2 THEN '2 vehiculos'
               ELSE '1 vehiculo' END;

-- KPI 09 (sustituye "calidad / reclamos", que no tiene datos en el modelo):
-- atencion de las solicitudes de desbloqueo que hacen los usuarios desde el portal
CREATE OR REPLACE VIEW vw_kpi09_atencion_solicitudes AS
SELECT TRUNC(CAST(fecha_solicitud AS DATE), 'MM') AS mes,
       COUNT(*) AS solicitudes,
       SUM(CASE WHEN estado = 'APROBADA' THEN 1 ELSE 0 END) AS aprobadas,
       SUM(CASE WHEN estado = 'RECHAZADA' THEN 1 ELSE 0 END) AS rechazadas,
       SUM(CASE WHEN estado = 'PENDIENTE' THEN 1 ELSE 0 END) AS pendientes,
       ROUND(AVG(CASE WHEN fecha_resolucion IS NOT NULL
                      THEN (CAST(fecha_resolucion AS DATE) - CAST(fecha_solicitud AS DATE)) * 24 END), 1) AS horas_promedio_respuesta
  FROM solicitud_desbloqueo
 GROUP BY TRUNC(CAST(fecha_solicitud AS DATE), 'MM');

-- INTEGRANTE 4 (Datos y BI) -----------------------------------------------------

-- KPI 10 Anomalias por regla y severidad
CREATE OR REPLACE VIEW vw_kpi10_anomalias_regla AS
SELECT rd.codigo, rd.nombre AS regla, ta.nivel_riesgo,
       COUNT(*) AS alertas,
       SUM(CASE WHEN a.fecha_hora >= SYSTIMESTAMP - INTERVAL '30' DAY THEN 1 ELSE 0 END) AS alertas_30d,
       COUNT(DISTINCT NVL(c.id_vehiculo, -c.id_persona)) AS vehiculos_o_personas
  FROM alerta a
  JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
  JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
  JOIN carga c ON c.id_carga = a.id_carga
 GROUP BY rd.codigo, rd.nombre, ta.nivel_riesgo;

-- KPI 11 Comportamiento horario y semanal de las cargas
CREATE OR REPLACE VIEW vw_kpi11_horario AS
SELECT TRUNC(CAST(fecha_hora AS DATE)) - TRUNC(CAST(fecha_hora AS DATE), 'IW') + 1 AS dia_num,   -- 1 = lunes
       TO_CHAR(fecha_hora, 'DY', 'NLS_DATE_LANGUAGE=SPANISH') AS dia,
       EXTRACT(HOUR FROM fecha_hora) AS hora,
       COUNT(*) AS cargas,
       SUM(CASE WHEN estado = 'BLOQUEADA' THEN 1 ELSE 0 END) AS bloqueadas,
       ROUND(SUM(cantidad_litros)) AS litros
  FROM carga
 GROUP BY TRUNC(CAST(fecha_hora AS DATE)) - TRUNC(CAST(fecha_hora AS DATE), 'IW') + 1,
          TO_CHAR(fecha_hora, 'DY', 'NLS_DATE_LANGUAGE=SPANISH'), EXTRACT(HOUR FROM fecha_hora);

-- KPI 12 Gestion de alertas: estados, tiempo de resolucion y reincidentes
CREATE OR REPLACE VIEW vw_kpi12_gestion_alertas AS
SELECT a.estado,
       COUNT(*) AS alertas,
       ROUND(AVG(CASE WHEN a.fecha_revision IS NOT NULL
                      THEN (CAST(a.fecha_revision AS DATE) - CAST(a.fecha_hora AS DATE)) * 24 END), 1) AS horas_promedio_resolucion,
       COUNT(DISTINCT CASE WHEN r.alertas_vehiculo >= 2 THEN r.clave END) AS reincidentes
  FROM alerta a
  JOIN carga c ON c.id_carga = a.id_carga
  JOIN (SELECT NVL(c.id_vehiculo, -c.id_persona) AS clave, COUNT(*) AS alertas_vehiculo
          FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
         GROUP BY NVL(c.id_vehiculo, -c.id_persona)) r ON r.clave = NVL(c.id_vehiculo, -c.id_persona)
 GROUP BY a.estado;

-- ----------------------------------------------------------------------------
-- 6. PERMISOS DE LA ANALITICA
--    Supervisor, auditoria y DBA ven los indicadores. Solo el DBA ejecuta los
--    procesos por lotes (RD-09) y el refresco de la vista materializada.
-- ----------------------------------------------------------------------------
DECLARE
    PROCEDURE g (p_priv VARCHAR2, p_obj VARCHAR2, p_roles VARCHAR2) IS
    BEGIN
        EXECUTE IMMEDIATE 'GRANT ' || p_priv || ' ON ' || p_obj || ' TO ' || p_roles;
    END;
BEGIN
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'vw_consumo_propietario', 'mv_consumo_diario_estacion',
                'vw_kpi01_esperado_real', 'vw_kpi02_doble_tanque', 'vw_kpi03_consumo_cilindrada',
                'vw_kpi04_balance_volumetrico', 'vw_kpi05_rendimiento_estacion', 'vw_kpi06_autonomia',
                'vw_kpi07_carga_cruzada', 'vw_kpi08_concentracion', 'vw_kpi09_atencion_solicitudes',
                'vw_kpi10_anomalias_regla', 'vw_kpi11_horario', 'vw_kpi12_gestion_alertas'))) LOOP
        -- el rol ESTACION ve los indicadores (agregados, sin datos personales) pero no la vista por propietario
        g('SELECT', t.obj, CASE WHEN t.obj LIKE 'vw\_kpi%' ESCAPE '\' THEN 'ROL_ESTACION, ' END ||
                           'ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA');
    END LOOP;
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'fn_consumo_acumulado', 'fn_consumo_esperado', 'fn_diferencia_esperado_real',
                'fn_clasificar_alerta', 'pr_analizar_historial', 'pr_reporte_estadistico'))) LOOP
        g('EXECUTE', t.obj, 'ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA');
    END LOOP;
    g('EXECUTE', 'pr_generar_alertas_exceso', 'ROL_DBA_TRAZIA');
    g('EXECUTE', 'pr_refrescar_resumen', 'ROL_DBA_TRAZIA');
END;
/
