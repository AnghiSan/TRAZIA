-- Cambios respecto al documento: se agrega CONNECT al inicio y el delimitador
-- @@ de DBeaver se reemplaza por / (en SQL*Plus @@ significa 'ejecutar archivo').
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN

-- ============================================================================
-- FASE 3: PROGRAMACIÓN PL/SQL, TRIGGERS, AUDITORÍA Y MOTOR DE DETECCIÓN
-- Ejecutar conectado como: TRAZIA_OWNER (delimitador / para SQL*Plus)
-- ============================================================================

-- 1. FUNCIÓN HAVERSINE PARA DISTANCIA GEOGRÁFICA EN KM (Regla RD-05)
CREATE OR REPLACE FUNCTION fn_distancia_haversine (
    p_lat1 IN NUMBER, p_lon1 IN NUMBER,
    p_lat2 IN NUMBER, p_lon2 IN NUMBER
) RETURN NUMBER DETERMINISTIC IS
    c_radio_tierra CONSTANT NUMBER := 6371;
    c_pi           CONSTANT NUMBER := 3.141592653589793;
    v_dlat NUMBER;
    v_dlon NUMBER;
    v_a    NUMBER;
    v_c    NUMBER;
BEGIN
    IF p_lat1 IS NULL OR p_lon1 IS NULL OR p_lat2 IS NULL OR p_lon2 IS NULL THEN
        RETURN 0;
    END IF;
    v_dlat := (p_lat2 - p_lat1) * c_pi / 180;
    v_dlon := (p_lon2 - p_lon1) * c_pi / 180;
    v_a := SIN(v_dlat / 2) * SIN(v_dlat / 2) +
           COS(p_lat1 * c_pi / 180) * COS(p_lat2 * c_pi / 180) *
           SIN(v_dlon / 2) * SIN(v_dlon / 2);
    v_c := 2 * ATAN2(SQRT(v_a), SQRT(1 - v_a));
    RETURN ROUND(c_radio_tierra * v_c, 2);
END;
/

-- 1b. CONTEXTO DE SESION Y HASH DE HUELLA
-- Variables de la sesion: el motor marca cuando bloquea una carga y las acciones
-- de supervision dejan aqui su observacion para el historial.
CREATE OR REPLACE PACKAGE pkg_contexto IS
    g_motor       BOOLEAN := FALSE;
    g_observacion VARCHAR2(400);
    -- fecha del evento de negocio que se esta registrando (datos historicos simulados o motor);
    -- si esta vacia, el historial usa la hora actual
    g_fecha_evento TIMESTAMP;
END pkg_contexto;
/

-- Hash SHA-256 de la plantilla de huella (RN-17: la huella nunca se guarda en claro)
CREATE OR REPLACE FUNCTION fn_hash (p_texto VARCHAR2) RETURN VARCHAR2 IS
    v VARCHAR2(64);
BEGIN
    IF p_texto IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT LOWER(RAWTOHEX(STANDARD_HASH(p_texto, 'SHA256'))) INTO v FROM dual;
    RETURN v;
END;
/

-- Clave del portal: SHA-256 con sal y 1000 iteraciones (formato S2$sal$iteraciones$hash).
-- Nunca se guarda la clave en claro (RS-04). fn_verificar_clave acepta tambien el formato antiguo S1.
CREATE OR REPLACE FUNCTION fn_hash_clave (p_sal VARCHAR2, p_clave VARCHAR2, p_iter NUMBER DEFAULT 1000) RETURN VARCHAR2 IS
    v VARCHAR2(64);
BEGIN
    v := fn_hash(p_sal || p_clave);
    FOR i IN 2 .. p_iter LOOP
        v := fn_hash(v || p_sal);
    END LOOP;
    RETURN 'S2$' || p_sal || '$' || p_iter || '$' || v;
END;
/

-- Formato NUEVO de la clave del portal (desde 2026-12-21): PBKDF2-HMAC-SHA256 con 600.000
-- iteraciones y sal aleatoria de 16 bytes, calculado por la web con hashlib (biblioteca estandar
-- de Python, mantenida). Formato P3$pbkdf2_sha256$iteraciones$sal_base64$hash_base64.
-- Oracle solo comprueba que el formato sea correcto; la verificacion la hace la web (app/seguridad.py).
-- Los formatos antiguos S1/S2 (SHA-256 propio) se aceptan una vez y se MIGRAN a P3 al iniciar sesion.
CREATE OR REPLACE FUNCTION fn_formato_p3 (p_hash VARCHAR2) RETURN BOOLEAN IS
BEGIN
    RETURN REGEXP_LIKE(p_hash, '^P3\$pbkdf2_sha256\$[0-9]{6,7}\$[A-Za-z0-9+/=]{16,44}\$[A-Za-z0-9+/=]{40,88}$');
END;
/

CREATE OR REPLACE FUNCTION fn_verificar_clave (p_guardada VARCHAR2, p_clave VARCHAR2) RETURN NUMBER IS
    v_sal VARCHAR2(40) := REGEXP_SUBSTR(p_guardada, '[^$]+', 1, 2);
BEGIN
    IF p_guardada IS NULL OR p_clave IS NULL THEN
        RETURN 0;
    ELSIF p_guardada LIKE 'S2$%' THEN
        RETURN CASE WHEN fn_hash_clave(v_sal, p_clave, TO_NUMBER(REGEXP_SUBSTR(p_guardada, '[^$]+', 1, 3))) = p_guardada
                    THEN 1 ELSE 0 END;
    ELSE
        RETURN CASE WHEN p_guardada = 'S1$' || v_sal || '$' || fn_hash(v_sal || p_clave) THEN 1 ELSE 0 END;
    END IF;
END;
/

-- Funcionario conectado (su cuenta de Oracle = funcionario.usuario)
CREATE OR REPLACE FUNCTION fn_funcionario_actual RETURN NUMBER IS
    v NUMBER;
BEGIN
    SELECT id_funcionario INTO v FROM funcionario
     WHERE usuario = SYS_CONTEXT('USERENV', 'SESSION_USER') AND estado = 'ACTIVO';
    RETURN v;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END;
/

CREATE OR REPLACE FUNCTION fn_rol_actual RETURN VARCHAR2 IS
    v funcionario.rol%TYPE;
BEGIN
    IF SYS_CONTEXT('USERENV', 'SESSION_USER') = 'TRAZIA_OWNER' THEN
        RETURN 'DBA';
    END IF;
    SELECT rol INTO v FROM funcionario
     WHERE usuario = SYS_CONTEXT('USERENV', 'SESSION_USER') AND estado = 'ACTIVO';
    RETURN v;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END;
/

CREATE OR REPLACE FUNCTION fn_estacion_actual RETURN NUMBER IS
    v NUMBER;
BEGIN
    SELECT id_estacion INTO v FROM funcionario
     WHERE usuario = SYS_CONTEXT('USERENV', 'SESSION_USER') AND estado = 'ACTIVO';
    RETURN v;
EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
END;
/

-- 2. TRIGGER DE VALIDACIÓN DE CARGA Y ASIGNACIÓN DE SUBVENCIÓN (RN-01, RN-05, RN-06, RF-11, RF-12)
CREATE OR REPLACE TRIGGER trg_carga_validacion_subv
BEFORE INSERT ON carga
FOR EACH ROW
DECLARE
    v_veh_estado   vehiculo.estado%TYPE;
    v_veh_comb     vehiculo.id_combustible%TYPE;
    v_veh_motivo   vehiculo.motivo_bloqueo%TYPE;
    v_placa        vehiculo.placa%TYPE;
    v_per_estado   persona.estado%TYPE;
    v_per_motivo   persona.motivo_bloqueo%TYPE;
    v_sur_estado   surtidor.estado%TYPE;
    v_sur_comb     surtidor.id_combustible%TYPE;
    v_est_estado   estacion.estado%TYPE;
    v_id_subv      subvencion_combustible.id_subvencion%TYPE;
    v_n            NUMBER;
BEGIN
    :NEW.metodo_verificacion := 'HUELLA';

    -- RF-11: la persona se identifica SOLO con su huella activa
    SELECT COUNT(*) INTO v_n FROM huella_digital
     WHERE id_huella = :NEW.id_huella AND id_persona = :NEW.id_persona AND estado = 'ACTIVA';
    IF v_n = 0 THEN
        RAISE_APPLICATION_ERROR(-20016, 'RF-11: La huella no corresponde a la persona o no esta activa. Carga rechazada.');
    END IF;

    SELECT estado, motivo_bloqueo INTO v_per_estado, v_per_motivo
      FROM persona WHERE id_persona = :NEW.id_persona;
    IF v_per_estado <> 'ACTIVO' THEN
        RAISE_APPLICATION_ERROR(-20011, 'RN-06: La persona esta en estado ' || v_per_estado || ' (' ||
            NVL(v_per_motivo, 'sin motivo') || '). Carga rechazada. Puede pedir el desbloqueo en el portal.');
    END IF;

    SELECT s.estado, s.id_combustible, e.estado
      INTO v_sur_estado, v_sur_comb, v_est_estado
      FROM surtidor s JOIN estacion e ON e.id_estacion = s.id_estacion
     WHERE s.id_surtidor = :NEW.id_surtidor;
    IF v_est_estado <> 'ACTIVA' THEN
        RAISE_APPLICATION_ERROR(-20012, 'RN-06: La estación de servicio está ' || v_est_estado || '.');
    END IF;
    IF v_sur_estado <> 'OPERATIVO' THEN
        RAISE_APPLICATION_ERROR(-20013, 'RN-06: El surtidor seleccionado está ' || v_sur_estado || '.');
    END IF;

    IF :NEW.tipo_despacho = 'VEHICULO' THEN
        SELECT placa, estado, id_combustible, motivo_bloqueo INTO v_placa, v_veh_estado, v_veh_comb, v_veh_motivo
          FROM vehiculo WHERE id_vehiculo = :NEW.id_vehiculo;
        IF v_veh_estado <> 'ACTIVO' THEN
            RAISE_APPLICATION_ERROR(-20010, 'RN-06: El vehículo ' || v_placa || ' esta en estado ' || v_veh_estado ||
                ' (' || NVL(v_veh_motivo, 'sin motivo') || '). Carga rechazada. Puede pedir el desbloqueo en el portal.');
        END IF;
        IF v_veh_comb <> v_sur_comb THEN
            RAISE_APPLICATION_ERROR(-20014, 'RN-05: El combustible del surtidor no coincide con el tipo de combustible del vehículo.');
        END IF;
    END IF;

    IF :NEW.id_subvencion IS NULL THEN
        BEGIN
            SELECT id_subvencion INTO v_id_subv
              FROM subvencion_combustible
             WHERE id_combustible = v_sur_comb
               AND segmento = 'GENERAL'
               AND TRUNC(:NEW.fecha_hora) >= fecha_inicio
               AND (fecha_fin IS NULL OR TRUNC(:NEW.fecha_hora) <= fecha_fin)
             FETCH FIRST 1 ROWS ONLY;
            :NEW.id_subvencion := v_id_subv;
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20015, 'RN-01: No existe una subvención vigente para este combustible en la fecha indicada.');
        END;
    END IF;
END;
/

-- 3. INTEGRIDAD DE CARGA: NO ELIMINAR Y NO REVERTIR ANULACIONES (RN-08, RS-08)
CREATE OR REPLACE TRIGGER trg_carga_inmutabilidad
BEFORE UPDATE OR DELETE ON carga
FOR EACH ROW
BEGIN
    IF DELETING THEN
        RAISE_APPLICATION_ERROR(-20020, 'RN-08: Las cargas no pueden eliminarse. Debe anularlas cambiando su estado.');
    END IF;
    IF UPDATING THEN
        IF :OLD.estado = 'BLOQUEADA' AND :NEW.estado <> 'BLOQUEADA' THEN
            RAISE_APPLICATION_ERROR(-20023, 'Una carga BLOQUEADA por el motor no cambia de estado (no fue despachada).');
        END IF;
        IF :NEW.estado = 'BLOQUEADA' AND :OLD.estado <> 'BLOQUEADA' AND NOT pkg_contexto.g_motor THEN
            RAISE_APPLICATION_ERROR(-20024, 'Solo el motor de deteccion puede bloquear una carga.');
        END IF;
        IF :NEW.cantidad_litros <> :OLD.cantidad_litros OR NVL(:NEW.id_vehiculo, -1) <> NVL(:OLD.id_vehiculo, -1)
           OR :NEW.id_persona <> :OLD.id_persona OR :NEW.fecha_hora <> :OLD.fecha_hora THEN
            RAISE_APPLICATION_ERROR(-20025, 'RN-08: Los datos de una carga no se modifican; solo su estado.');
        END IF;
        IF :OLD.estado = 'ANULADA' AND :NEW.estado = 'VALIDA' THEN
            RAISE_APPLICATION_ERROR(-20021, 'RS-08: Una carga ANULADA no puede volver a estado VALIDA.');
        END IF;
        IF :NEW.estado = 'ANULADA' AND (:NEW.motivo_anulacion IS NULL OR TRIM(:NEW.motivo_anulacion) = '') THEN
            RAISE_APPLICATION_ERROR(-20022, 'RN-08: Debe especificar un motivo para anular la carga.');
        END IF;
    END IF;
END;
/

-- 4. INMUTABILIDAD DE AUDITORÍA / HISTORIAL (RA-06, Escenario E-12)
CREATE OR REPLACE TRIGGER trg_historial_inmutable
BEFORE UPDATE OR DELETE ON historial
FOR EACH ROW
BEGIN
    RAISE_APPLICATION_ERROR(-20030, 'RA-06: Violación de seguridad. Los registros de auditoría en HISTORIAL son inmutables.');
END;
/

-- 5. TRIGGERS DE AUDITORÍA EN TABLAS CRÍTICAS (RN-16, RA-02, RA-07)
-- Fecha del evento de negocio en el historial (la fecha de auditoria fecha_hora es siempre SYSTIMESTAMP)
CREATE OR REPLACE TRIGGER trg_historial_fecha_evento
BEFORE INSERT ON historial
FOR EACH ROW
BEGIN
    :NEW.fecha_hora := SYSTIMESTAMP;
    IF :NEW.fecha_evento IS NULL THEN
        :NEW.fecha_evento := NVL(pkg_contexto.g_fecha_evento, SYSTIMESTAMP);
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_aud_carga
AFTER INSERT OR UPDATE ON carga
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario, fecha_evento)
        VALUES ('CARGA', :NEW.id_carga, 'INSERT', 'REGISTRO', NULL,
                'Veh:' || :NEW.id_vehiculo || '|Litros:' || :NEW.cantidad_litros || '|Est:' || :NEW.estado,
                :NEW.id_funcionario, :NEW.fecha_hora);
    ELSIF UPDATING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('CARGA', :NEW.id_carga, 'UPDATE', 'ESTADO',
                :OLD.estado || ' (' || :OLD.cantidad_litros || 'L)',
                :NEW.estado || ' - ' || NVL(:NEW.motivo_anulacion, 'Sin motivo'),
                :NEW.id_funcionario);
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_aud_alerta
AFTER UPDATE ON alerta
FOR EACH ROW
BEGIN
    INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario, fecha_evento)
    VALUES ('ALERTA', :NEW.id_alerta, 'UPDATE', 'ESTADO',
            :OLD.estado,
            :NEW.estado || ' | Obs: ' || NVL(:NEW.observacion, ''),
            :NEW.id_funcionario_revisor, :NEW.fecha_revision);
END;
/

CREATE OR REPLACE TRIGGER trg_aud_vehiculo
AFTER UPDATE ON vehiculo
FOR EACH ROW
BEGIN
    IF :OLD.estado <> :NEW.estado THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('VEHICULO', :NEW.id_vehiculo, 'UPDATE', 'ESTADO',
                :OLD.estado,
                :NEW.estado || ' | Motivo: ' || NVL(:NEW.motivo_bloqueo, 'N/A'));
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_aud_regla_deteccion
AFTER INSERT OR UPDATE ON regla_deteccion
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('REGLA_DETECCION', :NEW.id_regla, 'INSERT', 'UMBRAL', NULL,
                :NEW.codigo || ' Umbral=' || :NEW.valor_umbral || ' Ventana=' || :NEW.ventana_horas || 'h');
    ELSIF UPDATING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo)
        VALUES ('REGLA_DETECCION', :NEW.id_regla, 'UPDATE', 'CONFIGURACION',
                'Umbral=' || :OLD.valor_umbral || '|Ventana=' || :OLD.ventana_horas || '|Activa=' || :OLD.activa,
                'Umbral=' || :NEW.valor_umbral || '|Ventana=' || :NEW.ventana_horas || '|Activa=' || :NEW.activa);
    END IF;
END;
/

-- 6. MOTOR DE DETECCIÓN DE CARGAS IRREGULARES (RD-01 a RD-06, RF-14 a RF-16)
CREATE OR REPLACE TRIGGER trg_motor_deteccion_cargas
FOR INSERT ON carga
COMPOUND TRIGGER

    TYPE t_carga_rec IS RECORD (
        id_carga        carga.id_carga%TYPE,
        id_vehiculo     carga.id_vehiculo%TYPE,
        id_persona      carga.id_persona%TYPE,
        id_surtidor     carga.id_surtidor%TYPE,
        fecha_hora      carga.fecha_hora%TYPE,
        cantidad_litros carga.cantidad_litros%TYPE,
        estado          carga.estado%TYPE,
        tipo_despacho   carga.tipo_despacho%TYPE
    );
    TYPE t_carga_tab IS TABLE OF t_carga_rec INDEX BY PLS_INTEGER;
    g_cargas t_carga_tab;

    AFTER EACH ROW IS
        v_idx PLS_INTEGER := g_cargas.COUNT + 1;
    BEGIN
        IF :NEW.estado = 'VALIDA' THEN
            g_cargas(v_idx).id_carga        := :NEW.id_carga;
            g_cargas(v_idx).id_vehiculo     := :NEW.id_vehiculo;
            g_cargas(v_idx).id_persona      := :NEW.id_persona;
            g_cargas(v_idx).id_surtidor     := :NEW.id_surtidor;
            g_cargas(v_idx).fecha_hora      := :NEW.fecha_hora;
            g_cargas(v_idx).cantidad_litros := :NEW.cantidad_litros;
            g_cargas(v_idx).estado          := :NEW.estado;
            g_cargas(v_idx).tipo_despacho   := :NEW.tipo_despacho;
        END IF;
    END AFTER EACH ROW;

    AFTER STATEMENT IS
        v_id_tipo_veh    vehiculo.id_tipo_vehiculo%TYPE;
        v_cap_tanque     vehiculo.capacidad_tanque%TYPE;
        v_vol_max_tv     tipo_vehiculo.volumen_max_diario%TYPE;
        v_id_propietario propiedad_vehiculo.id_persona%TYPE;
        v_lat_actual     estacion.latitud%TYPE;
        v_lon_actual     estacion.longitud%TYPE;
        v_id_est_actual  estacion.id_estacion%TYPE;

        v_val_observado  NUMBER;
        v_umbral_efect   NUMBER;
        v_lat_prev       estacion.latitud%TYPE;
        v_lon_prev       estacion.longitud%TYPE;
        v_fh_prev        carga.fecha_hora%TYPE;
        v_dist_km        NUMBER;
        v_horas_dif      NUMBER;
        v_bidon          BOOLEAN;
        v_es_bidon_regla BOOLEAN;
        v_alertas        NUMBER;
        v_primera        VARCHAR2(200);
    BEGIN
        FOR i IN 1 .. g_cargas.COUNT LOOP
            v_bidon := g_cargas(i).tipo_despacho = 'BIDON';
            v_id_tipo_veh := NULL; v_cap_tanque := NULL; v_vol_max_tv := NULL;
            IF NOT v_bidon THEN
                SELECT v.id_tipo_vehiculo, v.capacidad_tanque, tv.volumen_max_diario
                  INTO v_id_tipo_veh, v_cap_tanque, v_vol_max_tv
                  FROM vehiculo v
                  JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
                 WHERE v.id_vehiculo = g_cargas(i).id_vehiculo;
            END IF;

            SELECT e.id_estacion, e.latitud, e.longitud
              INTO v_id_est_actual, v_lat_actual, v_lon_actual
              FROM surtidor s
              JOIN estacion e ON e.id_estacion = s.id_estacion
             WHERE s.id_surtidor = g_cargas(i).id_surtidor;

            BEGIN
                SELECT id_persona INTO v_id_propietario
                  FROM propiedad_vehiculo
                 WHERE id_vehiculo = g_cargas(i).id_vehiculo
                   AND fecha_fin IS NULL
                 FETCH FIRST 1 ROWS ONLY;
            EXCEPTION
                WHEN NO_DATA_FOUND THEN
                    v_id_propietario := g_cargas(i).id_persona;
            END;

            FOR r IN (
                SELECT * FROM regla_deteccion
                 WHERE activa = 'S'
                   AND parametro <> 'PCT_ESPERADO'          -- RD-09 es por lotes (pr_generar_alertas_exceso)
                   AND TRUNC(g_cargas(i).fecha_hora) >= fecha_inicio
                   AND (fecha_fin IS NULL OR TRUNC(g_cargas(i).fecha_hora) <= fecha_fin)
                   AND (id_tipo_vehiculo IS NULL OR id_tipo_vehiculo = v_id_tipo_veh)
            ) LOOP
                v_val_observado := 0;
                v_umbral_efect  := r.valor_umbral;
                -- RD-07 y RD-08 son reglas de bidones; las demas, de vehiculos
                v_es_bidon_regla := SUBSTR(r.codigo, 1, 5) IN ('RD-07', 'RD-08');

                IF v_bidon <> v_es_bidon_regla THEN
                    NULL;   -- la regla no aplica a este tipo de despacho

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-07' THEN
                    -- litros que la persona saco en bidones dentro de la ventana
                    SELECT NVL(SUM(cantidad_litros), 0) INTO v_val_observado
                      FROM carga
                     WHERE id_persona = g_cargas(i).id_persona AND tipo_despacho = 'BIDON'
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                          AND g_cargas(i).fecha_hora;
                    v_umbral_efect := r.valor_umbral * (1 + r.margen_error_pct / 100);

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-08' THEN
                    -- veces que la persona cargo bidones dentro de la ventana
                    SELECT COUNT(*) INTO v_val_observado
                      FROM carga
                     WHERE id_persona = g_cargas(i).id_persona AND tipo_despacho = 'BIDON'
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                          AND g_cargas(i).fecha_hora;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-01' THEN
                    IF r.ambito = 'PROPIETARIO' THEN
                        SELECT NVL(SUM(c.cantidad_litros), 0) INTO v_val_observado
                          FROM carga c
                          JOIN propiedad_vehiculo pv ON pv.id_vehiculo = c.id_vehiculo AND pv.fecha_fin IS NULL
                         WHERE pv.id_persona = v_id_propietario
                           AND c.estado = 'VALIDA'
                           AND c.fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                                AND g_cargas(i).fecha_hora;
                        -- 120 L por dueno, o el maximo diario del tipo de vehiculo MAS GRANDE que tiene
                        -- (quien tiene un camion carga mas de 120 L en un dia sin ser irregular)
                        SELECT GREATEST(r.valor_umbral, NVL(MAX(tv2.volumen_max_diario), 0)) * (1 + r.margen_error_pct / 100)
                          INTO v_umbral_efect
                          FROM propiedad_vehiculo pv2
                          JOIN vehiculo v2 ON v2.id_vehiculo = pv2.id_vehiculo
                          JOIN tipo_vehiculo tv2 ON tv2.id_tipo_vehiculo = v2.id_tipo_vehiculo
                         WHERE pv2.id_persona = v_id_propietario AND pv2.fecha_fin IS NULL;
                    ELSE
                        SELECT NVL(SUM(cantidad_litros), 0) INTO v_val_observado
                          FROM carga
                         WHERE id_vehiculo = g_cargas(i).id_vehiculo
                           AND estado = 'VALIDA'
                           AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                                AND g_cargas(i).fecha_hora;
                        -- umbral = % (valor_umbral) del maximo diario de SU tipo de vehiculo, mas el margen
                        v_umbral_efect := v_vol_max_tv * r.valor_umbral / 100 * (1 + r.margen_error_pct / 100);
                    END IF;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-02' THEN
                    SELECT COUNT(DISTINCT s.id_estacion) INTO v_val_observado
                      FROM carga c
                      JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                     WHERE c.id_vehiculo = g_cargas(i).id_vehiculo
                       AND c.estado = 'VALIDA'
                       AND c.fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-03' THEN
                    SELECT COUNT(*) INTO v_val_observado
                      FROM carga
                     WHERE id_vehiculo = g_cargas(i).id_vehiculo
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-04' THEN
                    SELECT ROUND((NVL(SUM(cantidad_litros), 0) / v_cap_tanque) * 100, 2) INTO v_val_observado
                      FROM carga
                     WHERE id_vehiculo = g_cargas(i).id_vehiculo
                       AND estado = 'VALIDA'
                       AND fecha_hora BETWEEN (g_cargas(i).fecha_hora - NUMTODSINTERVAL(r.ventana_horas, 'HOUR'))
                                            AND g_cargas(i).fecha_hora;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-05' THEN
                    BEGIN
                        SELECT e.latitud, e.longitud, c.fecha_hora
                          INTO v_lat_prev, v_lon_prev, v_fh_prev
                          FROM carga c
                          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                          JOIN estacion e ON e.id_estacion = s.id_estacion
                         WHERE c.id_vehiculo = g_cargas(i).id_vehiculo
                           AND c.estado = 'VALIDA'
                           AND c.id_carga <> g_cargas(i).id_carga
                           AND c.fecha_hora <= g_cargas(i).fecha_hora
                         ORDER BY c.fecha_hora DESC
                         FETCH FIRST 1 ROWS ONLY;

                        v_dist_km := fn_distancia_haversine(v_lat_prev, v_lon_prev, v_lat_actual, v_lon_actual);
                        v_horas_dif := (CAST(g_cargas(i).fecha_hora AS DATE) - CAST(v_fh_prev AS DATE)) * 24;
                        IF v_horas_dif > 0 AND v_dist_km > 5 THEN
                            v_val_observado := ROUND(v_dist_km / v_horas_dif, 2);
                        ELSIF v_horas_dif = 0 AND v_dist_km > 5 THEN
                            v_val_observado := 9999;
                        END IF;
                    EXCEPTION
                        WHEN NO_DATA_FOUND THEN
                            v_val_observado := 0;
                    END;

                ELSIF SUBSTR(r.codigo, 1, 5) = 'RD-06' THEN
                    v_val_observado := ROUND((g_cargas(i).cantidad_litros / v_cap_tanque) * 100, 2);
                    v_umbral_efect  := r.valor_umbral * (1 + r.margen_error_pct / 100);
                END IF;

                IF v_val_observado > v_umbral_efect THEN
                    INSERT INTO alerta (id_carga, id_regla, fecha_hora, valor_detectado, valor_umbral, detalle)
                    SELECT g_cargas(i).id_carga, r.id_regla, g_cargas(i).fecha_hora,
                           v_val_observado, ROUND(v_umbral_efect, 2),
                           'Regla ' || r.codigo || ' (' || r.nombre || '): detectado ' ||
                           v_val_observado || ' vs umbral ' || ROUND(v_umbral_efect, 2)
                      FROM DUAL
                     WHERE NOT EXISTS (
                         SELECT 1 FROM alerta a
                          WHERE a.id_carga = g_cargas(i).id_carga AND a.id_regla = r.id_regla
                     );
                END IF;
            END LOOP;

            -- BLOQUEO INMEDIATO: si la carga genero alguna alerta, la carga no se despacha
            -- y el vehiculo (o la persona, si eran bidones) queda bloqueado hasta que el
            -- supervisor apruebe una solicitud de desbloqueo.
            SELECT COUNT(*), MIN('Alerta #' || a.id_alerta || ' ' || rd.codigo || ': ' || rd.nombre)
              INTO v_alertas, v_primera
              FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
             WHERE a.id_carga = g_cargas(i).id_carga;
            IF v_alertas > 0 THEN
                pkg_contexto.g_motor := TRUE;
                pkg_contexto.g_fecha_evento := g_cargas(i).fecha_hora;
                UPDATE carga SET estado = 'BLOQUEADA',
                       motivo_anulacion = SUBSTR('Bloqueada por ' || v_alertas || ' alerta(s). ' || v_primera, 1, 250)
                 WHERE id_carga = g_cargas(i).id_carga;
                IF v_bidon THEN
                    UPDATE persona SET estado = 'BLOQUEADO', motivo_bloqueo = SUBSTR(v_primera, 1, 250)
                     WHERE id_persona = g_cargas(i).id_persona AND estado = 'ACTIVO';
                ELSE
                    UPDATE vehiculo SET estado = 'BLOQUEADO', motivo_bloqueo = SUBSTR(v_primera, 1, 250)
                     WHERE id_vehiculo = g_cargas(i).id_vehiculo AND estado = 'ACTIVO';
                END IF;
                pkg_contexto.g_motor := FALSE;
                pkg_contexto.g_fecha_evento := NULL;
            END IF;
        END LOOP;
        g_cargas.DELETE;
    EXCEPTION
        WHEN OTHERS THEN
            pkg_contexto.g_motor := FALSE;
            pkg_contexto.g_fecha_evento := NULL;
            g_cargas.DELETE;
            RAISE;
    END AFTER STATEMENT;
END trg_motor_deteccion_cargas;
/


-- ============================================================================
-- 7. AUDITORIA ADICIONAL: PERSONAS, FUNCIONARIOS Y SOLICITUDES DE DESBLOQUEO
-- ============================================================================
CREATE OR REPLACE TRIGGER trg_aud_persona
AFTER UPDATE ON persona
FOR EACH ROW
BEGIN
    IF :OLD.estado <> :NEW.estado THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('PERSONA', :NEW.id_persona, 'UPDATE', 'ESTADO', :OLD.estado,
                :NEW.estado || ' | Motivo: ' || NVL(:NEW.motivo_bloqueo, NVL(pkg_contexto.g_observacion, 'N/A')),
                fn_funcionario_actual);
    END IF;
    IF NVL(:OLD.telefono, '-') <> NVL(:NEW.telefono, '-') OR :OLD.nombres <> :NEW.nombres
       OR :OLD.apellido_paterno <> :NEW.apellido_paterno OR NVL(:OLD.direccion, '-') <> NVL(:NEW.direccion, '-') THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('PERSONA', :NEW.id_persona, 'UPDATE', 'DATOS',
                :OLD.nombres || ' ' || :OLD.apellido_paterno || ' | tel ' || :OLD.telefono || ' | ' || :OLD.direccion,
                :NEW.nombres || ' ' || :NEW.apellido_paterno || ' | tel ' || :NEW.telefono || ' | ' || :NEW.direccion,
                fn_funcionario_actual);
    END IF;
    IF NVL(:OLD.clave_portal, '-') <> NVL(:NEW.clave_portal, '-') THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('PERSONA', :NEW.id_persona, 'UPDATE', 'CLAVE_PORTAL', NULL, NVL(pkg_contexto.g_observacion, 'Clave del portal asignada'), fn_funcionario_actual);
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_aud_funcionario
AFTER INSERT OR UPDATE ON funcionario
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('FUNCIONARIO', :NEW.id_funcionario, 'INSERT', 'CUENTA', NULL,
                :NEW.usuario || ' rol ' || :NEW.rol || ' estacion ' || NVL(TO_CHAR(:NEW.id_estacion), '-'), NULL);
    ELSIF :OLD.estado <> :NEW.estado OR NVL(pkg_contexto.g_observacion, '-') <> '-' THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario)
        VALUES ('FUNCIONARIO', :NEW.id_funcionario, 'UPDATE', 'ESTADO', :OLD.estado,
                :NEW.estado || NVL2(pkg_contexto.g_observacion, ' | ' || pkg_contexto.g_observacion, ''), NULL);
    END IF;
END;
/

CREATE OR REPLACE TRIGGER trg_aud_solicitud
AFTER INSERT OR UPDATE ON solicitud_desbloqueo
FOR EACH ROW
BEGIN
    IF INSERTING THEN
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, fecha_evento)
        VALUES ('SOLICITUD_DESBLOQUEO', :NEW.id_solicitud, 'INSERT', 'SOLICITUD', NULL,
                'Persona ' || :NEW.id_persona || ', alerta ' || :NEW.id_alerta || ': ' || SUBSTR(:NEW.justificacion, 1, 300),
                :NEW.fecha_solicitud);
    ELSE
        INSERT INTO historial (tabla_afectada, id_registro, operacion, columna, valor_anterior, valor_nuevo, id_funcionario, fecha_evento)
        VALUES ('SOLICITUD_DESBLOQUEO', :NEW.id_solicitud, 'UPDATE', 'ESTADO', :OLD.estado,
                :NEW.estado || ' | ' || :NEW.respuesta, :NEW.id_funcionario, :NEW.fecha_resolucion);
    END IF;
END;
/

-- ============================================================================
-- 8. PAQUETES POR ROL (los roles operativos escriben SOLO por aqui, RS-05)
--    pkg_operacion   registrar cargas con huella   EMPLEADO, SUPERVISOR, DBA
--    pkg_registro    huellas y clave del portal     ESTACION, SUPERVISOR, DBA
--    pkg_supervision alertas, bloqueos, solicitudes SUPERVISOR (su estacion), DBA
--    pkg_admin       cuentas del personal           DBA
--    pkg_portal      portal del usuario             cuenta TRAZIA_PORTAL
-- ============================================================================
CREATE OR REPLACE PROCEDURE pr_exigir_rol (p_roles VARCHAR2) IS
    v_rol VARCHAR2(20) := fn_rol_actual;
BEGIN
    IF v_rol IS NULL OR INSTR(',' || p_roles || ',', ',' || v_rol || ',') = 0 THEN
        RAISE_APPLICATION_ERROR(-20001, 'Su rol (' || NVL(v_rol, 'ninguno') || ') no puede realizar esta operacion.');
    END IF;
END;
/

-- ---------------------------------------------------------------- pkg_operacion
CREATE OR REPLACE PACKAGE pkg_operacion IS
    PROCEDURE registrar_carga (
        p_tipo_despacho IN  VARCHAR2,          -- VEHICULO o BIDON
        p_placa         IN  VARCHAR2,          -- vacio si es BIDON
        p_ci            IN  VARCHAR2,
        p_huella        IN  VARCHAR2,          -- plantilla leida por el lector
        p_id_surtidor   IN  NUMBER,
        p_litros        IN  NUMBER,
        p_nro_factura   IN  VARCHAR2,
        p_bidones       IN  NUMBER   DEFAULT NULL,
        p_fecha_hora    IN  TIMESTAMP DEFAULT NULL,
        o_id_carga      OUT NUMBER,
        o_estado        OUT VARCHAR2,
        o_mensaje       OUT VARCHAR2);
END pkg_operacion;
/

CREATE OR REPLACE PACKAGE BODY pkg_operacion IS
    PROCEDURE registrar_carga (
        p_tipo_despacho IN VARCHAR2, p_placa IN VARCHAR2, p_ci IN VARCHAR2, p_huella IN VARCHAR2,
        p_id_surtidor IN NUMBER, p_litros IN NUMBER, p_nro_factura IN VARCHAR2, p_bidones IN NUMBER DEFAULT NULL,
        p_fecha_hora IN TIMESTAMP DEFAULT NULL, o_id_carga OUT NUMBER, o_estado OUT VARCHAR2, o_mensaje OUT VARCHAR2)
    IS
        v_rol      VARCHAR2(20) := fn_rol_actual;
        v_func     NUMBER := fn_funcionario_actual;
        v_est_sur  NUMBER;
        v_persona  NUMBER;
        v_huella   NUMBER;
        v_vehiculo NUMBER;
        v_tipo     VARCHAR2(10) := UPPER(NVL(p_tipo_despacho, 'VEHICULO'));
    BEGIN
        pr_exigir_rol('EMPLEADO,SUPERVISOR,DBA');
        IF v_func IS NULL THEN
            SELECT MIN(id_funcionario) INTO v_func FROM funcionario WHERE rol = 'DBA' AND estado = 'ACTIVO';
        END IF;
        SELECT id_estacion INTO v_est_sur FROM surtidor WHERE id_surtidor = p_id_surtidor;
        IF v_rol <> 'DBA' AND v_est_sur <> fn_estacion_actual THEN
            RAISE_APPLICATION_ERROR(-20002, 'Solo puede registrar cargas en los surtidores de su estacion.');
        END IF;

        BEGIN
            SELECT id_persona INTO v_persona FROM persona WHERE ci = TRIM(p_ci) FETCH FIRST 1 ROWS ONLY;
        EXCEPTION WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20031, 'No existe una persona con CI ' || TRIM(p_ci) || '.');
        END;
        -- RF-11: identificacion SOLO por huella
        IF TRIM(p_huella) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20016, 'Debe leer la huella de la persona para registrar la carga.');
        END IF;
        BEGIN
            SELECT id_huella INTO v_huella FROM huella_digital
             WHERE id_persona = v_persona AND estado = 'ACTIVA' AND plantilla_hash = fn_hash(TRIM(p_huella))
             FETCH FIRST 1 ROWS ONLY;
        EXCEPTION WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20016, 'La huella no coincide con ninguna huella activa de la persona con CI ' || TRIM(p_ci) || '. Carga rechazada.');
        END;

        IF v_tipo = 'VEHICULO' THEN
            BEGIN
                SELECT id_vehiculo INTO v_vehiculo FROM vehiculo WHERE placa = UPPER(TRIM(p_placa));
            EXCEPTION WHEN NO_DATA_FOUND THEN
                RAISE_APPLICATION_ERROR(-20030, 'No existe un vehiculo con placa ' || UPPER(TRIM(p_placa)) || '.');
            END;
        END IF;

        INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros,
                           metodo_verificacion, nro_factura, tipo_despacho, cantidad_bidones, id_huella)
        VALUES (v_vehiculo, v_persona, p_id_surtidor, v_func,
                CASE WHEN v_rol = 'DBA' THEN NVL(p_fecha_hora, SYSTIMESTAMP) ELSE SYSTIMESTAMP END,
                p_litros, 'HUELLA', UPPER(TRIM(p_nro_factura)), v_tipo,
                CASE WHEN v_tipo = 'BIDON' THEN NVL(p_bidones, 1) END, v_huella)
        RETURNING id_carga INTO o_id_carga;

        SELECT estado INTO o_estado FROM carga WHERE id_carga = o_id_carga;
        SELECT LISTAGG(rd.codigo || ' ' || rd.nombre || ' (detectado ' || a.valor_detectado || ', umbral ' || a.valor_umbral || ')', '|')
                 WITHIN GROUP (ORDER BY rd.prioridad, rd.codigo)
          INTO o_mensaje
          FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
         WHERE a.id_carga = o_id_carga;
    END registrar_carga;
END pkg_operacion;
/

-- ---------------------------------------------------------------- pkg_registro
CREATE OR REPLACE PACKAGE pkg_registro IS
    PROCEDURE registrar_huella (p_id_persona NUMBER, p_dedo VARCHAR2, p_plantilla VARCHAR2, p_calidad NUMBER);
    -- p_hash: hash PBKDF2 (P3$...) calculado por la web. Sin p_hash (solo scripts de instalacion)
    -- se guarda en el formato antiguo S2 y se migra a P3 en el primer inicio de sesion.
    PROCEDURE fijar_clave_portal (p_id_persona NUMBER, p_clave VARCHAR2, p_hash VARCHAR2 DEFAULT NULL);
END pkg_registro;
/

CREATE OR REPLACE PACKAGE BODY pkg_registro IS
    PROCEDURE registrar_huella (p_id_persona NUMBER, p_dedo VARCHAR2, p_plantilla VARCHAR2, p_calidad NUMBER) IS
    BEGIN
        pr_exigir_rol('ESTACION,SUPERVISOR,DBA');
        IF TRIM(p_plantilla) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20017, 'Lea la huella antes de guardarla.');
        END IF;
        -- la huella anterior del mismo dedo queda revocada (RN-04)
        UPDATE huella_digital SET estado = 'REVOCADA'
         WHERE id_persona = p_id_persona AND dedo = p_dedo AND estado = 'ACTIVA';
        INSERT INTO huella_digital (id_persona, dedo, plantilla_hash, calidad)
        VALUES (p_id_persona, p_dedo, fn_hash(TRIM(p_plantilla)), p_calidad);
    END;

    PROCEDURE fijar_clave_portal (p_id_persona NUMBER, p_clave VARCHAR2, p_hash VARCHAR2 DEFAULT NULL) IS
        v_sal VARCHAR2(24) := SUBSTR(RAWTOHEX(SYS_GUID()), 1, 12) || DBMS_RANDOM.STRING('X', 12);
    BEGIN
        pr_exigir_rol('ESTACION,SUPERVISOR,DBA');
        IF p_clave IS NULL OR LENGTH(p_clave) < 8 OR NOT REGEXP_LIKE(p_clave, '[0-9]')
           OR NOT REGEXP_LIKE(p_clave, '[A-Za-z]') THEN
            RAISE_APPLICATION_ERROR(-20018, 'La clave del portal debe tener al menos 8 caracteres, con letras y numeros.');
        END IF;
        IF p_hash IS NOT NULL AND NOT fn_formato_p3(p_hash) THEN
            RAISE_APPLICATION_ERROR(-20019, 'Formato de clave no valido.');
        END IF;
        UPDATE persona SET clave_portal = NVL(p_hash, fn_hash_clave(v_sal, p_clave)) WHERE id_persona = p_id_persona;
    END;
END pkg_registro;
/

-- ---------------------------------------------------------------- pkg_supervision
CREATE OR REPLACE PACKAGE pkg_supervision IS
    PROCEDURE revisar_alerta (p_id_alerta NUMBER, p_estado VARCHAR2, p_observacion VARCHAR2);
    PROCEDURE cambiar_estado_vehiculo (p_id_vehiculo NUMBER, p_estado VARCHAR2, p_motivo VARCHAR2);
    PROCEDURE cambiar_estado_persona (p_id_persona NUMBER, p_estado VARCHAR2, p_motivo VARCHAR2);
    PROCEDURE resolver_solicitud (p_id_solicitud NUMBER, p_aprobar VARCHAR2, p_respuesta VARCHAR2);
    PROCEDURE anular_carga (p_id_carga NUMBER, p_motivo VARCHAR2);
END pkg_supervision;
/

CREATE OR REPLACE PACKAGE BODY pkg_supervision IS
    -- El supervisor solo actua sobre lo ocurrido en SU estacion; el DBA sobre todo
    PROCEDURE exigir_estacion (p_cantidad NUMBER) IS
    BEGIN
        IF fn_rol_actual <> 'DBA' AND p_cantidad = 0 THEN
            RAISE_APPLICATION_ERROR(-20003, 'Solo puede actuar sobre cargas, alertas y bloqueos de su estacion.');
        END IF;
    END;

    FUNCTION cargas_en_mi_estacion (p_id_vehiculo NUMBER, p_id_persona NUMBER) RETURN NUMBER IS
        v NUMBER;
    BEGIN
        SELECT COUNT(*) INTO v FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor
         WHERE (c.id_vehiculo = p_id_vehiculo OR c.id_persona = p_id_persona)
           AND s.id_estacion = NVL(fn_estacion_actual, s.id_estacion);
        RETURN v;
    END;

    PROCEDURE revisar_alerta (p_id_alerta NUMBER, p_estado VARCHAR2, p_observacion VARCHAR2) IS
        v NUMBER;
    BEGIN
        pr_exigir_rol('SUPERVISOR,DBA');
        SELECT COUNT(*) INTO v FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
          JOIN surtidor s ON s.id_surtidor = c.id_surtidor
         WHERE a.id_alerta = p_id_alerta AND s.id_estacion = NVL(fn_estacion_actual, s.id_estacion);
        exigir_estacion(v);
        IF p_estado IN ('ATENDIDA', 'DESCARTADA') AND TRIM(p_observacion) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20004, 'Para cerrar o descartar una alerta escriba una observacion (RN-11).');
        END IF;
        UPDATE alerta SET estado = p_estado, observacion = NVL(TRIM(p_observacion), observacion),
               id_funcionario_revisor = fn_funcionario_actual, fecha_revision = SYSTIMESTAMP
         WHERE id_alerta = p_id_alerta;
    END;

    PROCEDURE cambiar_estado_vehiculo (p_id_vehiculo NUMBER, p_estado VARCHAR2, p_motivo VARCHAR2) IS
    BEGIN
        pr_exigir_rol('SUPERVISOR,DBA');
        exigir_estacion(cargas_en_mi_estacion(p_id_vehiculo, NULL));
        IF TRIM(p_motivo) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20005, 'Indique el motivo del cambio de estado.');
        END IF;
        pkg_contexto.g_observacion := SUBSTR(p_motivo, 1, 400);
        UPDATE vehiculo SET estado = p_estado,
               motivo_bloqueo = CASE WHEN p_estado = 'ACTIVO' THEN NULL ELSE SUBSTR(p_motivo, 1, 250) END
         WHERE id_vehiculo = p_id_vehiculo;
        pkg_contexto.g_observacion := NULL;
    END;

    PROCEDURE cambiar_estado_persona (p_id_persona NUMBER, p_estado VARCHAR2, p_motivo VARCHAR2) IS
    BEGIN
        pr_exigir_rol('SUPERVISOR,DBA');
        exigir_estacion(cargas_en_mi_estacion(NULL, p_id_persona));
        IF TRIM(p_motivo) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20005, 'Indique el motivo del cambio de estado.');
        END IF;
        pkg_contexto.g_observacion := SUBSTR(p_motivo, 1, 400);
        UPDATE persona SET estado = p_estado,
               motivo_bloqueo = CASE WHEN p_estado = 'ACTIVO' THEN NULL ELSE SUBSTR(p_motivo, 1, 250) END
         WHERE id_persona = p_id_persona;
        pkg_contexto.g_observacion := NULL;
    END;

    PROCEDURE resolver_solicitud (p_id_solicitud NUMBER, p_aprobar VARCHAR2, p_respuesta VARCHAR2) IS
        s solicitud_desbloqueo%ROWTYPE;
        v NUMBER;
    BEGIN
        pr_exigir_rol('SUPERVISOR,DBA');
        SELECT * INTO s FROM solicitud_desbloqueo WHERE id_solicitud = p_id_solicitud;
        IF s.estado <> 'PENDIENTE' THEN
            RAISE_APPLICATION_ERROR(-20006, 'La solicitud ya fue resuelta.');
        END IF;
        SELECT COUNT(*) INTO v FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
          JOIN surtidor su ON su.id_surtidor = c.id_surtidor
         WHERE a.id_alerta = s.id_alerta AND su.id_estacion = NVL(fn_estacion_actual, su.id_estacion);
        exigir_estacion(v);
        IF TRIM(p_respuesta) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20007, 'Escriba la respuesta para el usuario.');
        END IF;
        UPDATE solicitud_desbloqueo
           SET estado = CASE WHEN p_aprobar = 'S' THEN 'APROBADA' ELSE 'RECHAZADA' END,
               id_funcionario = fn_funcionario_actual, fecha_resolucion = SYSTIMESTAMP, respuesta = TRIM(p_respuesta)
         WHERE id_solicitud = p_id_solicitud;
        IF p_aprobar = 'S' THEN
            pkg_contexto.g_observacion := 'Solicitud #' || p_id_solicitud || ' aprobada';
            IF s.id_vehiculo IS NOT NULL THEN
                UPDATE vehiculo SET estado = 'ACTIVO', motivo_bloqueo = NULL
                 WHERE id_vehiculo = s.id_vehiculo AND estado = 'BLOQUEADO';
            ELSE
                UPDATE persona SET estado = 'ACTIVO', motivo_bloqueo = NULL
                 WHERE id_persona = s.id_persona AND estado = 'BLOQUEADO';
            END IF;
            pkg_contexto.g_observacion := NULL;
            UPDATE alerta SET estado = 'ATENDIDA', observacion = 'Desbloqueo aprobado: ' || TRIM(p_respuesta),
                   id_funcionario_revisor = fn_funcionario_actual, fecha_revision = SYSTIMESTAMP
             WHERE id_alerta = s.id_alerta AND estado IN ('PENDIENTE', 'EN_REVISION');
        END IF;
    END;

    PROCEDURE anular_carga (p_id_carga NUMBER, p_motivo VARCHAR2) IS
        v NUMBER;
    BEGIN
        pr_exigir_rol('SUPERVISOR,DBA');
        SELECT COUNT(*) INTO v FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor
         WHERE c.id_carga = p_id_carga AND s.id_estacion = NVL(fn_estacion_actual, s.id_estacion);
        exigir_estacion(v);
        UPDATE carga SET estado = 'ANULADA', motivo_anulacion = TRIM(p_motivo), id_funcionario = NVL(fn_funcionario_actual, id_funcionario)
         WHERE id_carga = p_id_carga AND estado = 'VALIDA';
        IF SQL%ROWCOUNT = 0 THEN
            RAISE_APPLICATION_ERROR(-20008, 'Solo se anulan cargas en estado VALIDA.');
        END IF;
    END;
END pkg_supervision;
/

-- ---------------------------------------------------------------- pkg_admin
CREATE OR REPLACE PACKAGE pkg_admin IS
    PROCEDURE crear_personal (p_usuario VARCHAR2, p_clave VARCHAR2, p_id_persona NUMBER, p_rol VARCHAR2,
                              p_id_estacion NUMBER, p_institucion VARCHAR2, p_cargo VARCHAR2);
    PROCEDURE cambiar_estado_personal (p_id_funcionario NUMBER, p_estado VARCHAR2);
    PROCEDURE restablecer_clave (p_id_funcionario NUMBER, p_clave VARCHAR2);
END pkg_admin;
/

CREATE OR REPLACE PACKAGE BODY pkg_admin IS
    FUNCTION rol_oracle (p_rol VARCHAR2) RETURN VARCHAR2 IS
    BEGIN
        RETURN CASE p_rol WHEN 'EMPLEADO' THEN 'ROL_EMPLEADO' WHEN 'ESTACION' THEN 'ROL_ESTACION'
                          WHEN 'SUPERVISOR' THEN 'ROL_SUPERVISOR' WHEN 'AUDITORIA' THEN 'ROL_AUDITORIA'
                          WHEN 'DBA' THEN 'ROL_DBA_TRAZIA' END;
    END;

    FUNCTION clave_valida (p VARCHAR2) RETURN VARCHAR2 IS
    BEGIN
        -- Misma politica que ORA12C_STRONG_VERIFY_FUNCTION del perfil PRF_TRAZIA (CIS)
        IF p IS NULL OR LENGTH(p) < 9 OR INSTR(p, '"') > 0
           OR REGEXP_COUNT(p, '[0-9]') < 2 OR REGEXP_COUNT(p, '[A-Z]') < 2 OR REGEXP_COUNT(p, '[a-z]') < 2
           OR REGEXP_COUNT(p, '[^A-Za-z0-9]') < 2 THEN
            RAISE_APPLICATION_ERROR(-20041, 'La clave debe tener al menos 9 caracteres: 2 mayusculas, 2 minusculas, 2 numeros y 2 simbolos (sin comillas).');
        END IF;
        RETURN p;
    END;

    FUNCTION usuario_de (p_id NUMBER) RETURN VARCHAR2 IS
        v funcionario.usuario%TYPE;
    BEGIN
        SELECT usuario INTO v FROM funcionario WHERE id_funcionario = p_id;
        RETURN v;
    END;

    -- Crea la cuenta de Oracle del funcionario con UNO de los 5 roles y el perfil PRF_TRAZIA
    PROCEDURE crear_personal (p_usuario VARCHAR2, p_clave VARCHAR2, p_id_persona NUMBER, p_rol VARCHAR2,
                              p_id_estacion NUMBER, p_institucion VARCHAR2, p_cargo VARCHAR2) IS
        v_usuario VARCHAR2(40) := UPPER(TRIM(p_usuario));
        v_clave   VARCHAR2(100) := clave_valida(p_clave);
        v_id      NUMBER;
    BEGIN
        pr_exigir_rol('DBA');
        IF NOT REGEXP_LIKE(v_usuario, '^[A-Z][A-Z0-9_]{2,29}$') THEN
            RAISE_APPLICATION_ERROR(-20040, 'El usuario debe empezar con letra y tener solo letras, numeros o _ (3 a 30).');
        END IF;
        IF rol_oracle(p_rol) IS NULL THEN
            RAISE_APPLICATION_ERROR(-20042, 'Rol no valido. Use EMPLEADO, ESTACION, SUPERVISOR, AUDITORIA o DBA.');
        END IF;
        INSERT INTO funcionario (id_persona, usuario, rol, institucion, cargo, id_estacion)
        VALUES (p_id_persona, v_usuario, p_rol, p_institucion, p_cargo,
                CASE WHEN p_rol IN ('AUDITORIA', 'DBA') THEN NULL ELSE p_id_estacion END)
        RETURNING id_funcionario INTO v_id;
        BEGIN
            EXECUTE IMMEDIATE 'CREATE USER ' || v_usuario || ' IDENTIFIED BY "' || v_clave ||
                              '" PROFILE PRF_TRAZIA DEFAULT TABLESPACE TBS_TRAZIA_DATA TEMPORARY TABLESPACE TEMP';
            EXECUTE IMMEDIATE 'GRANT ' || rol_oracle(p_rol) || ' TO ' || v_usuario;
        EXCEPTION
            WHEN OTHERS THEN
                DELETE FROM funcionario WHERE id_funcionario = v_id;
                COMMIT;
                IF SQLCODE = -1920 THEN
                    RAISE_APPLICATION_ERROR(-20043, 'Ya existe una cuenta de Oracle llamada ' || v_usuario || '.');
                END IF;
                RAISE;
        END;
    END;

    PROCEDURE cambiar_estado_personal (p_id_funcionario NUMBER, p_estado VARCHAR2) IS
        v_usuario VARCHAR2(40) := usuario_de(p_id_funcionario);
    BEGIN
        pr_exigir_rol('DBA');
        IF v_usuario = SYS_CONTEXT('USERENV', 'SESSION_USER') THEN
            RAISE_APPLICATION_ERROR(-20044, 'No puede desactivar su propia cuenta.');
        END IF;
        UPDATE funcionario SET estado = p_estado,
               fecha_baja = CASE WHEN p_estado = 'ACTIVO' THEN NULL ELSE SYSDATE END
         WHERE id_funcionario = p_id_funcionario;
        EXECUTE IMMEDIATE 'ALTER USER ' || v_usuario || ' ACCOUNT ' || CASE WHEN p_estado = 'ACTIVO' THEN 'UNLOCK' ELSE 'LOCK' END;
    END;

    PROCEDURE restablecer_clave (p_id_funcionario NUMBER, p_clave VARCHAR2) IS
        v_usuario VARCHAR2(40) := usuario_de(p_id_funcionario);
        v_clave   VARCHAR2(100) := clave_valida(p_clave);
    BEGIN
        pr_exigir_rol('DBA');
        pkg_contexto.g_observacion := 'Clave restablecida';
        UPDATE funcionario SET estado = estado WHERE id_funcionario = p_id_funcionario;
        pkg_contexto.g_observacion := NULL;
        EXECUTE IMMEDIATE 'ALTER USER ' || v_usuario || ' IDENTIFIED BY "' || v_clave || '" ACCOUNT UNLOCK';
    END;
END pkg_admin;
/

-- ---------------------------------------------------------------- pkg_portal (portal del usuario)
-- El usuario (conductor o duenio) entra con su CI y la clave que le dio la estacion.
-- Solo ve SUS cargas, SUS vehiculos y SUS alertas, y puede pedir el desbloqueo.
CREATE OR REPLACE PACKAGE pkg_portal IS
    -- Inicio de sesion unico de la web: la persona escribe su correo, celular o CI.
    -- cuenta_de devuelve la cuenta de Oracle si es funcionario activo (la web inicia sesion con ella);
    -- si no lo es, la web valida la clave del portal con iniciar_sesion.
    FUNCTION cuenta_de (p_identificador VARCHAR2) RETURN VARCHAR2;
    -- datos_acceso: id de la persona y su clave guardada (hash). La web verifica el hash PBKDF2.
    PROCEDURE datos_acceso (p_identificador VARCHAR2, o_id OUT NUMBER, o_clave OUT VARCHAR2);
    -- iniciar_sesion: solo para claves en formato antiguo (S1/S2); devuelve id_persona o NULL
    FUNCTION iniciar_sesion (p_identificador VARCHAR2, p_clave VARCHAR2) RETURN NUMBER;
    -- migrar_clave: tras un inicio de sesion correcto con formato antiguo, guarda el hash PBKDF2
    PROCEDURE migrar_clave (p_id_persona NUMBER, p_clave VARCHAR2, p_hash VARCHAR2);
    -- Crear cuenta nueva / recuperar clave: la persona ya registrada en una estacion (con huella)
    -- demuestra quien es con su CI, fecha de nacimiento y celular registrados.
    PROCEDURE activar_cuenta (p_ci VARCHAR2, p_fecha_nac DATE, p_celular VARCHAR2, p_clave VARCHAR2, p_recuperar VARCHAR2,
                              p_hash VARCHAR2 DEFAULT NULL);
    FUNCTION mi_perfil (p_id_persona NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION mis_vehiculos (p_id_persona NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION mis_cargas (p_id_persona NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION mis_bloqueos (p_id_persona NUMBER) RETURN SYS_REFCURSOR;
    FUNCTION mis_solicitudes (p_id_persona NUMBER) RETURN SYS_REFCURSOR;
    PROCEDURE solicitar_desbloqueo (p_id_persona NUMBER, p_id_alerta NUMBER, p_justificacion VARCHAR2);
END pkg_portal;
/

CREATE OR REPLACE PACKAGE BODY pkg_portal IS
    FUNCTION persona_de (p_identificador VARCHAR2) RETURN NUMBER IS
        v_id  NUMBER;
        v_txt VARCHAR2(120) := LOWER(TRIM(p_identificador));
    BEGIN
        SELECT id_persona INTO v_id FROM persona
         WHERE ci = v_txt OR LOWER(email) = v_txt
            OR REGEXP_REPLACE(telefono, '[^0-9]', '') = REGEXP_REPLACE(v_txt, '[^0-9]', '') AND LENGTH(REGEXP_REPLACE(v_txt, '[^0-9]', '')) >= 7
         ORDER BY CASE WHEN ci = v_txt THEN 0 WHEN LOWER(email) = v_txt THEN 1 ELSE 2 END
         FETCH FIRST 1 ROWS ONLY;
        RETURN v_id;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN RETURN NULL;
    END;

    FUNCTION cuenta_de (p_identificador VARCHAR2) RETURN VARCHAR2 IS
        v_usuario funcionario.usuario%TYPE;
        v_persona NUMBER := persona_de(p_identificador);
    BEGIN
        SELECT f.usuario INTO v_usuario FROM funcionario f
         WHERE f.estado = 'ACTIVO'
           AND (f.usuario = UPPER(TRIM(p_identificador)) OR f.id_persona = v_persona)
         FETCH FIRST 1 ROWS ONLY;
        RETURN v_usuario;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN RETURN NULL;
    END;

    FUNCTION iniciar_sesion (p_identificador VARCHAR2, p_clave VARCHAR2) RETURN NUMBER IS
        v_id    NUMBER := persona_de(p_identificador);
        v_clave persona.clave_portal%TYPE;
    BEGIN
        IF v_id IS NULL THEN
            RETURN NULL;
        END IF;
        SELECT clave_portal INTO v_clave FROM persona WHERE id_persona = v_id;
        IF v_clave LIKE 'P3$%' THEN
            RETURN NULL;     -- formato nuevo: lo verifica la web
        END IF;
        RETURN CASE WHEN fn_verificar_clave(v_clave, p_clave) = 1 THEN v_id END;
    END;

    PROCEDURE datos_acceso (p_identificador VARCHAR2, o_id OUT NUMBER, o_clave OUT VARCHAR2) IS
    BEGIN
        o_id := persona_de(p_identificador);
        IF o_id IS NOT NULL THEN
            SELECT clave_portal INTO o_clave FROM persona WHERE id_persona = o_id AND estado <> 'INACTIVO';
        END IF;
    EXCEPTION
        WHEN NO_DATA_FOUND THEN o_id := NULL; o_clave := NULL;
    END;

    PROCEDURE migrar_clave (p_id_persona NUMBER, p_clave VARCHAR2, p_hash VARCHAR2) IS
        v_clave persona.clave_portal%TYPE;
    BEGIN
        SELECT clave_portal INTO v_clave FROM persona WHERE id_persona = p_id_persona;
        -- solo si la clave actual es antigua y coincide (nadie puede cambiar una clave ajena)
        IF v_clave LIKE 'P3$%' OR fn_verificar_clave(v_clave, p_clave) = 0 OR NOT fn_formato_p3(p_hash) THEN
            RAISE_APPLICATION_ERROR(-20063, 'No se pudo actualizar la clave.');
        END IF;
        pkg_contexto.g_observacion := 'Clave migrada a PBKDF2-SHA256';
        UPDATE persona SET clave_portal = p_hash WHERE id_persona = p_id_persona;
        pkg_contexto.g_observacion := NULL;
    EXCEPTION
        WHEN OTHERS THEN
            pkg_contexto.g_observacion := NULL;
            RAISE;
    END;

    PROCEDURE activar_cuenta (p_ci VARCHAR2, p_fecha_nac DATE, p_celular VARCHAR2, p_clave VARCHAR2, p_recuperar VARCHAR2,
                              p_hash VARCHAR2 DEFAULT NULL) IS
        v_id    NUMBER;
        v_clave persona.clave_portal%TYPE;
        v_sal   VARCHAR2(24) := SUBSTR(RAWTOHEX(SYS_GUID()), 1, 12) || DBMS_RANDOM.STRING('X', 12);
    BEGIN
        IF p_clave IS NULL OR LENGTH(p_clave) < 8 OR NOT REGEXP_LIKE(p_clave, '[0-9]') OR NOT REGEXP_LIKE(p_clave, '[A-Za-z]') THEN
            RAISE_APPLICATION_ERROR(-20061, 'La clave debe tener al menos 8 caracteres, con letras y numeros.');
        END IF;
        BEGIN
            SELECT id_persona, clave_portal INTO v_id, v_clave FROM persona
             WHERE ci = TRIM(p_ci) AND fecha_nacimiento = TRUNC(p_fecha_nac)
               AND REGEXP_REPLACE(telefono, '[^0-9]', '') = REGEXP_REPLACE(p_celular, '[^0-9]', '')
               AND estado <> 'INACTIVO'
               AND EXISTS (SELECT 1 FROM huella_digital h WHERE h.id_persona = persona.id_persona AND h.estado = 'ACTIVA');
        EXCEPTION
            WHEN NO_DATA_FOUND THEN
                -- mensaje generico: no revela si el CI existe
                RAISE_APPLICATION_ERROR(-20060, 'Los datos no coinciden con una persona registrada. Verifique o acuda a su estacion.');
        END;
        IF p_recuperar = 'N' AND v_clave IS NOT NULL THEN
            RAISE_APPLICATION_ERROR(-20062, 'Esta persona ya tiene cuenta. Use "Olvidaste tu contrasena" para cambiar la clave.');
        END IF;
        pkg_contexto.g_observacion := CASE WHEN p_recuperar = 'S' THEN 'Clave recuperada desde el portal' ELSE 'Cuenta creada desde el portal' END;
        IF p_hash IS NOT NULL AND NOT fn_formato_p3(p_hash) THEN
            RAISE_APPLICATION_ERROR(-20064, 'Formato de clave no valido.');
        END IF;
        UPDATE persona SET clave_portal = NVL(p_hash, fn_hash_clave(v_sal, p_clave)) WHERE id_persona = v_id;
        pkg_contexto.g_observacion := NULL;
    END;

    FUNCTION mi_perfil (p_id_persona NUMBER) RETURN SYS_REFCURSOR IS
        c SYS_REFCURSOR;
    BEGIN
        OPEN c FOR SELECT nombres || ' ' || apellido_paterno || ' ' || apellido_materno AS nombre,
                          ci || ' ' || expedido AS ci, estado, motivo_bloqueo
                     FROM persona WHERE id_persona = p_id_persona;
        RETURN c;
    END;

    FUNCTION mis_vehiculos (p_id_persona NUMBER) RETURN SYS_REFCURSOR IS
        c SYS_REFCURSOR;
    BEGIN
        OPEN c FOR SELECT v.placa, v.marca || ' ' || v.modelo AS vehiculo, cb.nombre AS combustible,
                          v.capacidad_tanque, v.estado, v.motivo_bloqueo
                     FROM propiedad_vehiculo pv JOIN vehiculo v ON v.id_vehiculo = pv.id_vehiculo
                     JOIN combustible cb ON cb.id_combustible = v.id_combustible
                    WHERE pv.id_persona = p_id_persona AND pv.fecha_fin IS NULL ORDER BY v.placa;
        RETURN c;
    END;

    FUNCTION mis_cargas (p_id_persona NUMBER) RETURN SYS_REFCURSOR IS
        c SYS_REFCURSOR;
    BEGIN
        OPEN c FOR SELECT c.id_carga, c.fecha_hora, e.nombre AS estacion, cb.nombre AS combustible,
                          NVL(v.placa, 'BIDONES (' || c.cantidad_bidones || ')') AS destino,
                          c.cantidad_litros, ROUND(c.cantidad_litros * sc.precio_venta, 2) AS total_bs,
                          c.estado,
                          (SELECT LISTAGG(rd.codigo, ', ') WITHIN GROUP (ORDER BY rd.codigo)
                             FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
                            WHERE a.id_carga = c.id_carga) AS alertas
                     FROM carga c
                     JOIN surtidor s ON s.id_surtidor = c.id_surtidor
                     JOIN estacion e ON e.id_estacion = s.id_estacion
                     JOIN combustible cb ON cb.id_combustible = s.id_combustible
                     JOIN subvencion_combustible sc ON sc.id_subvencion = c.id_subvencion
                     LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
                    WHERE c.id_persona = p_id_persona
                       OR c.id_vehiculo IN (SELECT id_vehiculo FROM propiedad_vehiculo
                                             WHERE id_persona = p_id_persona AND fecha_fin IS NULL)
                    ORDER BY c.fecha_hora DESC;
        RETURN c;
    END;

    -- Alertas que bloquearon a la persona o a uno de sus vehiculos y siguen bloqueando
    FUNCTION mis_bloqueos (p_id_persona NUMBER) RETURN SYS_REFCURSOR IS
        c SYS_REFCURSOR;
    BEGIN
        OPEN c FOR SELECT a.id_alerta, a.fecha_hora, rd.codigo || ' ' || rd.nombre AS regla, a.detalle,
                          NVL(v.placa, 'Persona (bidones)') AS bloqueado,
                          (SELECT MAX(sd.estado) KEEP (DENSE_RANK LAST ORDER BY sd.fecha_solicitud)
                             FROM solicitud_desbloqueo sd WHERE sd.id_alerta = a.id_alerta) AS solicitud
                     FROM alerta a
                     JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
                     JOIN carga c ON c.id_carga = a.id_carga
                     LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
                     LEFT JOIN persona p ON p.id_persona = c.id_persona
                    WHERE c.estado = 'BLOQUEADA'
                      AND ((c.tipo_despacho = 'BIDON' AND c.id_persona = p_id_persona AND p.estado = 'BLOQUEADO')
                        OR (c.tipo_despacho = 'VEHICULO' AND v.estado = 'BLOQUEADO'
                            AND (c.id_persona = p_id_persona OR c.id_vehiculo IN
                                 (SELECT id_vehiculo FROM propiedad_vehiculo WHERE id_persona = p_id_persona AND fecha_fin IS NULL))))
                    ORDER BY a.fecha_hora DESC;
        RETURN c;
    END;

    FUNCTION mis_solicitudes (p_id_persona NUMBER) RETURN SYS_REFCURSOR IS
        c SYS_REFCURSOR;
    BEGIN
        OPEN c FOR SELECT sd.id_solicitud, sd.fecha_solicitud, sd.id_alerta, NVL(v.placa, 'Bidones') AS bloqueo,
                          sd.justificacion, sd.estado, sd.respuesta, sd.fecha_resolucion
                     FROM solicitud_desbloqueo sd LEFT JOIN vehiculo v ON v.id_vehiculo = sd.id_vehiculo
                    WHERE sd.id_persona = p_id_persona ORDER BY sd.fecha_solicitud DESC;
        RETURN c;
    END;

    PROCEDURE solicitar_desbloqueo (p_id_persona NUMBER, p_id_alerta NUMBER, p_justificacion VARCHAR2) IS
        v_veh  NUMBER;
        v_tipo carga.tipo_despacho%TYPE;
        v_n    NUMBER;
    BEGIN
        IF TRIM(p_justificacion) IS NULL OR LENGTH(TRIM(p_justificacion)) < 10 THEN
            RAISE_APPLICATION_ERROR(-20050, 'Explique en al menos 10 letras por que pide el desbloqueo.');
        END IF;
        SELECT c.id_vehiculo, c.tipo_despacho INTO v_veh, v_tipo
          FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
         WHERE a.id_alerta = p_id_alerta
           AND (c.id_persona = p_id_persona OR c.id_vehiculo IN
                (SELECT id_vehiculo FROM propiedad_vehiculo WHERE id_persona = p_id_persona AND fecha_fin IS NULL));
        SELECT COUNT(*) INTO v_n FROM solicitud_desbloqueo WHERE id_alerta = p_id_alerta AND estado = 'PENDIENTE';
        IF v_n > 0 THEN
            RAISE_APPLICATION_ERROR(-20051, 'Ya hay una solicitud pendiente para este bloqueo.');
        END IF;
        INSERT INTO solicitud_desbloqueo (id_persona, id_alerta, id_vehiculo, justificacion)
        VALUES (p_id_persona, p_id_alerta, CASE WHEN v_tipo = 'VEHICULO' THEN v_veh END, TRIM(p_justificacion));
    EXCEPTION
        WHEN NO_DATA_FOUND THEN
            RAISE_APPLICATION_ERROR(-20052, 'Esa alerta no corresponde a sus cargas o vehiculos.');
    END;
END pkg_portal;
/
