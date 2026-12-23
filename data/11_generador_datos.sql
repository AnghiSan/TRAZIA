-- ============================================================================
-- GENERADOR DE DATOS SINTETICOS DE TRAZIA (reproducible: semilla 20261216)
--   * 17 estaciones nuevas (Cochabamba, Quillacollo, Sacaba, Tiquipaya, Colcapirhua,
--     Oruro y Santa Cruz) -> 20 estaciones con las 3 de demostracion
--   * 1000 personas ficticias + personal de cada estacion (supervisor, estacion, empleado)
--   * 1500 vehiculos (60% autos, 25% camionetas, 7% camiones, 8% motos)
--   * ~6 meses de cargas hasta AYER, pasando por el motor de deteccion real
--     (cada carga se inserta en orden cronologico y el motor decide si la bloquea)
--   * 10 propietarios con 5 vehiculos cada uno (concentracion) y ~460 segundos vehiculos
--   * Casos anomalos inyectados: frecuencia, multiples estaciones, carga mayor al tanque,
--     desplazamiento imposible, volumen diario, concentracion por propietario y bidones
--   * Revision simulada del supervisor: los bloqueos antiguos se atienden o descartan
--     (a veces por solicitud del usuario); los de los ultimos 12 dias quedan pendientes
--   * Recepciones de combustible mensuales y conteo fisico final
-- Todos los nombres, CI, telefonos, placas y correos son FICTICIOS.
-- Las fechas dependen del dia y de la hora de instalacion (SYSDATE y SYSTIMESTAMP): el numero exacto de cargas cambia un poco entre instalaciones.
-- Se ejecuta como TRAZIA_OWNER despues de 10_datos_base.sql. Tarda unos minutos.
-- ============================================================================
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN
SET SERVEROUTPUT ON SIZE UNLIMITED

DROP TABLE IF EXISTS gen_evento PURGE;
CREATE TABLE gen_evento (
    fecha_hora  TIMESTAMP     NOT NULL,
    id_vehiculo NUMBER,
    id_persona  NUMBER        NOT NULL,
    est_idx     NUMBER        NOT NULL,      -- estacion (indice 1..17 del generador)
    id_comb     NUMBER        NOT NULL,
    litros      NUMBER(10,2)  NOT NULL,
    tipo        VARCHAR2(10)  NOT NULL,      -- VEHICULO o BIDON
    bidones     NUMBER,
    caso        VARCHAR2(20)  NOT NULL       -- NORMAL o el caso anomalo inyectado
) TABLESPACE TBS_TRAZIA_DATA;

DECLARE
    c_personas  CONSTANT PLS_INTEGER := 1000;
    c_vehiculos CONSTANT PLS_INTEGER := 1500;
    v_hoy       DATE := TRUNC(SYSDATE);
    v_ini       DATE := GREATEST(TRUNC(SYSDATE) - 183, DATE '2026-01-01');
    v_pend      DATE := TRUNC(SYSDATE) - 12;     -- bloqueos desde aqui quedan pendientes

    TYPE t_num IS TABLE OF NUMBER INDEX BY PLS_INTEGER;
    TYPE t_txt IS TABLE OF VARCHAR2(60) INDEX BY PLS_INTEGER;
    TYPE t_num_k IS TABLE OF NUMBER INDEX BY VARCHAR2(20);
    TYPE t_ts_k  IS TABLE OF TIMESTAMP INDEX BY VARCHAR2(20);

    -- estaciones nuevas
    e_id t_num; e_ciudad t_num; e_emp t_num; e_sup t_num; e_cod t_txt;
    sur  t_num;                                -- (est_idx * 10 + combustible) -> id_surtidor
    -- personas
    p_id t_num; p_huella t_num; p_ciudad t_num; h_de t_num; cons t_num;
    -- vehiculos
    v_id t_num; v_tanque t_num; v_tipo t_num; v_comb t_num; v_home t_num; v_chofer t_num;
    v_factor t_num; v_ciudad t_num; v_duenio t_num;
    -- bloqueos pendientes de resolver (clave 'V<id>' o 'P<id>')
    b_desbloqueo t_ts_k; b_carga t_num_k; b_modo t_num_k; b_sup t_num_k;
    v_clave VARCHAR2(20);

    v_nombres  sys.odcivarchar2list := sys.odcivarchar2list(
        'Ana','Luis','Carla','Jorge','Paola','Marco','Silvia','Diego','Lucia','Raul','Veronica','Hector',
        'Gabriela','Fernando','Daniela','Oscar','Monica','Ricardo','Andrea','Victor','Natalia','Sergio',
        'Claudia','Javier','Roxana','Edwin','Marcela','Ivan','Lorena','Wilson','Fabiola','Rodrigo',
        'Carmen','Alvaro','Jimena','Gonzalo','Ximena','Ramiro','Noelia','Pablo');
    v_apellidos sys.odcivarchar2list := sys.odcivarchar2list(
        'Aguilar','Arce','Barrientos','Camacho','Cespedes','Colque','Cruz','Delgado','Escobar','Fernandez',
        'Gomez','Guzman','Herrera','Ibanez','Jimenez','Lopez','Medina','Montano','Nina','Ortiz','Peredo',
        'Quiroga','Ramos','Rocha','Salazar','Siles','Soliz','Terrazas','Torrico','Urquidi','Vasquez',
        'Velasco','Villarroel','Zambrana','Zurita','Antezana','Claros','Ferrufino','Galarza','Heredia');
    v_colores sys.odcivarchar2list := sys.odcivarchar2list('Blanco','Plata','Gris','Negro','Rojo','Azul','Verde','Beige');
    -- horas del dia con su peso (picos de manana, mediodia y tarde)
    v_horas  sys.odcinumberlist := sys.odcinumberlist(6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22);
    v_pesos  sys.odcinumberlist := sys.odcinumberlist(4,7,8,6,5,5,7,7,5,5,6,8,9,8,5,3,2);

    n_ins NUMBER := 0; n_bloq NUMBER := 0; n_salt NUMBER := 0; n_sol NUMBER := 0;
    v_tmp NUMBER; v_ts TIMESTAMP; v_t DATE; v_lit NUMBER; v_e NUMBER; v_e2 NUMBER; v_e3 NUMBER;
    a1 NUMBER; a2 NUMBER; a3 NUMBER; a4 NUMBER; v_txt VARCHAR2(60);
    v_r NUMBER; v_idc NUMBER; v_est VARCHAR2(15); v_seq NUMBER := 0; v_rd09 NUMBER;

    FUNCTION rnd (a NUMBER, b NUMBER) RETURN NUMBER IS BEGIN RETURN a + DBMS_RANDOM.VALUE * (b - a); END;
    FUNCTION rint (a NUMBER, b NUMBER) RETURN NUMBER IS BEGIN RETURN TRUNC(DBMS_RANDOM.VALUE(a, b + 1)); END;
    FUNCTION elegir (l sys.odcivarchar2list) RETURN VARCHAR2 IS BEGIN RETURN l(rint(1, l.COUNT)); END;

    -- hora del dia segun los picos (2% de cargas nocturnas)
    FUNCTION hora_del_dia RETURN NUMBER IS
        r NUMBER; acum NUMBER := 0;
    BEGIN
        IF DBMS_RANDOM.VALUE < 0.02 THEN
            RETURN CASE WHEN DBMS_RANDOM.VALUE < 0.5 THEN 23 ELSE rint(0, 5) END;
        END IF;
        r := DBMS_RANDOM.VALUE * 100;
        FOR i IN 1 .. v_horas.COUNT LOOP
            acum := acum + v_pesos(i);
            IF r < acum THEN RETURN v_horas(i); END IF;
        END LOOP;
        RETURN 18;
    END;

    -- estacion al azar de una ciudad (1 Cochabamba, 2 Oruro, 3 Santa Cruz), distinta de p_no
    FUNCTION estacion_de (p_ciudad NUMBER, p_no NUMBER DEFAULT -1) RETURN NUMBER IS
        e NUMBER;
    BEGIN
        LOOP
            e := CASE p_ciudad WHEN 1 THEN rint(1, 13) WHEN 2 THEN rint(14, 15) ELSE rint(16, 17) END;
            EXIT WHEN e <> p_no;
        END LOOP;
        RETURN e;
    END;

    PROCEDURE evento (p_fh TIMESTAMP, p_veh NUMBER, p_per NUMBER, p_est NUMBER, p_comb NUMBER,
                      p_lit NUMBER, p_tipo VARCHAR2, p_bid NUMBER, p_caso VARCHAR2) IS
    BEGIN
        IF p_fh < CAST(v_hoy AS TIMESTAMP) AND p_fh >= CAST(v_ini AS TIMESTAMP) THEN
            INSERT INTO gen_evento VALUES (p_fh, p_veh, p_per, p_est, p_comb, ROUND(p_lit, 2), p_tipo, p_bid, p_caso);
        END IF;
    END;

    FUNCTION momento (p_dia DATE, p_hora NUMBER DEFAULT NULL) RETURN TIMESTAMP IS
    BEGIN
        RETURN CAST(p_dia + NVL(p_hora, hora_del_dia) / 24 + rint(0, 59) / 1440 AS TIMESTAMP);
    END;

    -- dia al azar para un caso anomalo: 20% en los ultimos 12 dias (quedan pendientes)
    FUNCTION dia_anomalia RETURN DATE IS
    BEGIN
        IF DBMS_RANDOM.VALUE < 0.2 THEN RETURN v_hoy - rint(1, 11); END IF;
        RETURN v_ini + rint(10, v_hoy - v_ini - 13);
    END;

    -- Revision simulada del supervisor de la estacion
    PROCEDURE resolver (p_clave VARCHAR2) IS
        v_ts_r  TIMESTAMP := b_desbloqueo(p_clave);
        v_modo  NUMBER := b_modo(p_clave);
        v_c     NUMBER := b_carga(p_clave);
        v_sup   NUMBER := b_sup(p_clave);
        v_per   NUMBER; v_veh NUMBER; v_ida NUMBER; v_tipo carga.tipo_despacho%TYPE; v_fc TIMESTAMP;
    BEGIN
        SELECT id_persona, id_vehiculo, tipo_despacho, fecha_hora INTO v_per, v_veh, v_tipo, v_fc
          FROM carga WHERE id_carga = v_c;
        SELECT MIN(id_alerta) INTO v_ida FROM alerta WHERE id_carga = v_c;
        pkg_contexto.g_observacion := 'Revision del supervisor (datos simulados)';
        pkg_contexto.g_fecha_evento := v_ts_r;   -- el historial guarda la fecha simulada de la revision
        a1 := rint(2, 10); a2 := rint(22, 30);
        IF v_modo IN (1, 2) THEN
            -- el usuario pidio el desbloqueo desde el portal
            INSERT INTO solicitud_desbloqueo (id_persona, id_alerta, id_vehiculo, fecha_solicitud, justificacion,
                                              estado, id_funcionario, fecha_resolucion, respuesta)
            VALUES (v_per, v_ida, CASE WHEN v_tipo = 'VEHICULO' THEN v_veh END,
                    v_fc + NUMTODSINTERVAL(a1, 'HOUR'),
                    'Solicito el desbloqueo: la carga fue para trabajo y puedo presentar respaldo.',
                    CASE WHEN v_modo = 1 THEN 'APROBADA' ELSE 'RECHAZADA' END, v_sup,
                    CASE WHEN v_modo = 1 THEN v_ts_r ELSE v_fc + NUMTODSINTERVAL(a2, 'HOUR') END,
                    CASE WHEN v_modo = 1 THEN 'Se verifico el respaldo. Desbloqueo aprobado.'
                         ELSE 'Sin respaldo suficiente. Se mantiene el bloqueo hasta la revision.' END);
            n_sol := n_sol + 1;
        END IF;
        UPDATE alerta
           SET estado = CASE WHEN v_modo IN (1, 3) THEN 'ATENDIDA' WHEN v_modo = 4 THEN 'DESCARTADA' ELSE 'ATENDIDA' END,
               observacion = CASE v_modo WHEN 1 THEN 'Desbloqueo aprobado por solicitud del usuario'
                                         WHEN 2 THEN 'Revisado tras rechazo de la solicitud; se levanta el bloqueo con advertencia'
                                         WHEN 3 THEN 'Revisado: uso irregular confirmado, se advierte al usuario'
                                         ELSE 'Revisado: falso positivo, carga justificada' END,
               id_funcionario_revisor = v_sup, fecha_revision = v_ts_r
         WHERE id_carga = v_c AND estado IN ('PENDIENTE', 'EN_REVISION');
        IF v_tipo = 'VEHICULO' THEN
            UPDATE vehiculo SET estado = 'ACTIVO', motivo_bloqueo = NULL WHERE id_vehiculo = v_veh AND estado = 'BLOQUEADO';
        ELSE
            UPDATE persona SET estado = 'ACTIVO', motivo_bloqueo = NULL WHERE id_persona = v_per AND estado = 'BLOQUEADO';
        END IF;
        pkg_contexto.g_observacion := NULL;
        pkg_contexto.g_fecha_evento := NULL;
        b_desbloqueo.DELETE(p_clave);
    END;

    -- TRUE si la clave sigue bloqueada en el momento p_ts (y resuelve la que ya vencio)
    FUNCTION bloqueado (p_clave VARCHAR2, p_ts TIMESTAMP) RETURN BOOLEAN IS
    BEGIN
        IF NOT b_desbloqueo.EXISTS(p_clave) THEN
            RETURN FALSE;
        ELSIF b_desbloqueo(p_clave) IS NULL OR b_desbloqueo(p_clave) > p_ts THEN
            RETURN TRUE;
        END IF;
        resolver(p_clave);
        RETURN FALSE;
    END;
BEGIN
    DBMS_RANDOM.SEED(20261216);
    DBMS_OUTPUT.PUT_LINE('Periodo: ' || TO_CHAR(v_ini, 'YYYY-MM-DD') || ' a ' || TO_CHAR(v_hoy - 1, 'YYYY-MM-DD'));

    -- 1. MUNICIPIOS Y 17 ESTACIONES ------------------------------------------------
    INSERT INTO municipio (nombre, departamento) VALUES ('Quillacollo', 'Cochabamba');
    INSERT INTO municipio (nombre, departamento) VALUES ('Sacaba', 'Cochabamba');
    INSERT INTO municipio (nombre, departamento) VALUES ('Tiquipaya', 'Cochabamba');
    INSERT INTO municipio (nombre, departamento) VALUES ('Colcapirhua', 'Cochabamba');
    INSERT INTO municipio (nombre, departamento) VALUES ('Oruro', 'Oruro');

    FOR x IN (
        SELECT * FROM (
            SELECT 1 n, 'CALACALA' cod, 'Estacion Cala Cala' nom, 'Cochabamba' mun, -17.3730 lat, -66.1650 lon, 1 ciu FROM dual UNION ALL
            SELECT 2, 'QUERU', 'Estacion Queru Queru', 'Cochabamba', -17.3700, -66.1500, 1 FROM dual UNION ALL
            SELECT 3, 'SARCO', 'Estacion Sarco', 'Cochabamba', -17.3800, -66.1750, 1 FROM dual UNION ALL
            SELECT 4, 'RECOLETA', 'Estacion Recoleta', 'Cochabamba', -17.3750, -66.1550, 1 FROM dual UNION ALL
            SELECT 5, 'TUPURAYA', 'Estacion Tupuraya', 'Cochabamba', -17.3880, -66.1400, 1 FROM dual UNION ALL
            SELECT 6, 'AMERICA', 'Estacion Av. America', 'Cochabamba', -17.3780, -66.1600, 1 FROM dual UNION ALL
            SELECT 7, 'BGALINDO', 'Estacion Blanco Galindo', 'Cochabamba', -17.3950, -66.1900, 1 FROM dual UNION ALL
            SELECT 8, 'PETROLERA', 'Estacion Av. Petrolera', 'Cochabamba', -17.4200, -66.1200, 1 FROM dual UNION ALL
            SELECT 9, 'ZONASUR', 'Estacion Zona Sur', 'Cochabamba', -17.4200, -66.1600, 1 FROM dual UNION ALL
            SELECT 10, 'TIQUIPAYA', 'Estacion Tiquipaya', 'Tiquipaya', -17.3380, -66.2150, 1 FROM dual UNION ALL
            SELECT 11, 'QUILLA', 'Estacion Quillacollo', 'Quillacollo', -17.3950, -66.2770, 1 FROM dual UNION ALL
            SELECT 12, 'SACABA', 'Estacion Sacaba', 'Sacaba', -17.3980, -66.0400, 1 FROM dual UNION ALL
            SELECT 13, 'COLCA', 'Estacion Colcapirhua', 'Colcapirhua', -17.3900, -66.2350, 1 FROM dual UNION ALL
            SELECT 14, 'ORURO', 'Estacion Oruro Centro', 'Oruro', -17.9690, -67.1150, 2 FROM dual UNION ALL
            SELECT 15, 'ORURONORTE', 'Estacion Oruro Norte', 'Oruro', -17.9500, -67.1100, 2 FROM dual UNION ALL
            SELECT 16, 'CUARTOANILLO', 'Estacion Cuarto Anillo', 'Santa Cruz de la Sierra', -17.7700, -63.1800, 3 FROM dual UNION ALL
            SELECT 17, 'PLAN3000', 'Estacion Plan 3000', 'Santa Cruz de la Sierra', -17.8100, -63.1400, 3 FROM dual)
        ORDER BY n
    ) LOOP
        INSERT INTO estacion (codigo_anh, nombre, razon_social, nit, direccion, id_municipio, latitud, longitud,
                              telefono, fecha_habilitacion)
        VALUES ('ANH-TRZ-' || LPAD(x.n, 3, '0'), x.nom, 'Servicios ' || INITCAP(x.cod) || ' SRL',
                TO_CHAR(4000000000 + x.n * 1013), 'Avenida principal ' || (100 + x.n * 7),
                (SELECT id_municipio FROM municipio WHERE nombre = x.mun), x.lat, x.lon,
                TO_CHAR(4400000 + x.n * 17), DATE '2020-01-01')
        RETURNING id_estacion INTO e_id(x.n);
        e_ciudad(x.n) := x.ciu;
        e_cod(x.n) := x.cod;
        INSERT INTO surtidor (id_estacion, numero, lado, id_combustible, nro_serie, fecha_instalacion)
        VALUES (e_id(x.n), 1, 'A', 1, 'SRT-' || x.cod || '-1A', DATE '2020-01-01') RETURNING id_surtidor INTO sur(x.n * 10 + 1);
        INSERT INTO surtidor (id_estacion, numero, lado, id_combustible, nro_serie, fecha_instalacion)
        VALUES (e_id(x.n), 1, 'B', 2, 'SRT-' || x.cod || '-1B', DATE '2020-01-01') RETURNING id_surtidor INTO sur(x.n * 10 + 2);
        INSERT INTO surtidor (id_estacion, numero, lado, id_combustible, nro_serie, fecha_instalacion)
        VALUES (e_id(x.n), 2, 'A', 3, 'SRT-' || x.cod || '-2A', DATE '2020-01-01') RETURNING id_surtidor INTO sur(x.n * 10 + 3);
    END LOOP;

    -- 2. PERSONAS (1000 usuarios + 51 de personal) Y SUS HUELLAS ----------------------
    FOR i IN 1 .. c_personas + 51 LOOP
        DECLARE
            v_nom VARCHAR2(40) := elegir(v_nombres);
            v_ap1 VARCHAR2(40) := elegir(v_apellidos);
            v_ap2 VARCHAR2(40) := elegir(v_apellidos);
            v_ciu NUMBER;
            v_ci  VARCHAR2(20) := TO_CHAR(2100000 + i * 791);
            v_mun NUMBER;
        BEGIN
            v_r := DBMS_RANDOM.VALUE;
            v_ciu := CASE WHEN v_r < 0.70 THEN 1 WHEN v_r < 0.82 THEN 2 ELSE 3 END;
            a1 := rint(1, 6); a2 := rint(0, 16000); a3 := rint(30, 900); a4 := rint(70, 99);
            v_txt := 'Calle ' || rint(1, 99) || ' Nro. ' || rint(10, 900);
            SELECT id_municipio INTO v_mun FROM municipio
             WHERE nombre = CASE v_ciu WHEN 1 THEN CASE a1 WHEN 1 THEN 'Quillacollo' WHEN 2 THEN 'Sacaba' ELSE 'Cochabamba' END
                                       WHEN 2 THEN 'Oruro' ELSE 'Santa Cruz de la Sierra' END;
            INSERT INTO persona (ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento,
                                 telefono, email, direccion, id_municipio, fecha_registro)
            VALUES (v_ci, CASE v_ciu WHEN 1 THEN 'CB' WHEN 2 THEN 'OR' ELSE 'SC' END, v_nom, v_ap1, v_ap2,
                    DATE '1960-01-01' + a2, TO_CHAR(60000000 + i * 1931),
                    LOWER(SUBSTR(v_nom, 1, 1) || v_ap1) || i || '@correo.test',
                    v_txt, v_mun, v_ini - a3)
            RETURNING id_persona INTO p_id(i);
            p_ciudad(i) := v_ciu;
            a1 := rint(1, 30);
            INSERT INTO huella_digital (id_persona, dedo, plantilla_hash, calidad, fecha_registro)
            VALUES (p_id(i), 'INDICE_DER', fn_hash('HUELLA-' || v_ci), a4, v_ini - a1)
            RETURNING id_huella INTO p_huella(i);
            h_de(p_id(i)) := p_huella(i);
        END;
    END LOOP;
    COMMIT;

    -- 3. PERSONAL DE CADA ESTACION NUEVA (cuentas de Oracle con su rol) -------------------
    FOR n IN 1 .. 17 LOOP
        pkg_admin.crear_personal('SUP_' || e_cod(n), '&&DEMO_PWD', p_id(c_personas + n), 'SUPERVISOR', e_id(n),
                                 'ANH', 'Supervisor ' || INITCAP(e_cod(n)));
        pkg_admin.crear_personal('EST_' || e_cod(n), '&&DEMO_PWD', p_id(c_personas + 17 + n), 'ESTACION', e_id(n),
                                 'Servicios ' || INITCAP(e_cod(n)) || ' SRL', 'Encargado de estacion');
        pkg_admin.crear_personal('EMP_' || e_cod(n), '&&DEMO_PWD', p_id(c_personas + 34 + n), 'EMPLEADO', e_id(n),
                                 'Servicios ' || INITCAP(e_cod(n)) || ' SRL', 'Playero');
        SELECT id_funcionario INTO e_sup(n) FROM funcionario WHERE usuario = 'SUP_' || e_cod(n);
        SELECT id_funcionario INTO e_emp(n) FROM funcionario WHERE usuario = 'EMP_' || e_cod(n);
    END LOOP;

    -- 4. VEHICULOS Y PROPIETARIOS ------------------------------------------------------
    FOR i IN 1 .. c_vehiculos LOOP
        DECLARE
            v_marca VARCHAR2(30); v_modelo VARCHAR2(30); v_cc NUMBER; v_uso VARCHAR2(30) := 'PARTICULAR';
        BEGIN
            v_r := DBMS_RANDOM.VALUE;
            IF v_r < 0.60 THEN
                v_tipo(i) := 1; v_tanque(i) := rint(40, 55);
                v_comb(i) := CASE WHEN DBMS_RANDOM.VALUE < 0.85 THEN 1 ELSE 3 END;
                CASE rint(1, 10)
                    WHEN 1 THEN v_marca := 'Toyota'; v_modelo := 'Corolla'; v_cc := 1800;
                    WHEN 2 THEN v_marca := 'Suzuki'; v_modelo := 'Swift'; v_cc := 1200;
                    WHEN 3 THEN v_marca := 'Nissan'; v_modelo := 'Sentra'; v_cc := 1600;
                    WHEN 4 THEN v_marca := 'Hyundai'; v_modelo := 'Accent'; v_cc := 1400;
                    WHEN 5 THEN v_marca := 'Kia'; v_modelo := 'Rio'; v_cc := 1400;
                    WHEN 6 THEN v_marca := 'Toyota'; v_modelo := 'Yaris'; v_cc := 1500;
                    WHEN 7 THEN v_marca := 'Volkswagen'; v_modelo := 'Gol'; v_cc := 1600;
                    WHEN 8 THEN v_marca := 'Chevrolet'; v_modelo := 'Sail'; v_cc := 1500;
                    WHEN 9 THEN v_marca := 'Toyota'; v_modelo := 'Probox'; v_cc := 1500; v_uso := 'SERVICIO_PUBLICO';
                    ELSE v_marca := 'Mazda'; v_modelo := '3'; v_cc := 2000;
                END CASE;
            ELSIF v_r < 0.85 THEN
                v_tipo(i) := 2; v_tanque(i) := rint(65, 90);
                CASE rint(1, 7)
                    WHEN 1 THEN v_marca := 'Toyota'; v_modelo := 'Hilux'; v_cc := 2800; v_comb(i) := 2;
                    WHEN 2 THEN v_marca := 'Nissan'; v_modelo := 'Frontier'; v_cc := 2500; v_comb(i) := 2;
                    WHEN 3 THEN v_marca := 'Mitsubishi'; v_modelo := 'L200'; v_cc := 2400; v_comb(i) := 2;
                    WHEN 4 THEN v_marca := 'Toyota'; v_modelo := 'Land Cruiser'; v_cc := 4200; v_comb(i) := 2;
                    WHEN 5 THEN v_marca := 'Ford'; v_modelo := 'Ranger'; v_cc := 3200; v_comb(i) := 2;
                    WHEN 6 THEN v_marca := 'Toyota'; v_modelo := 'RAV4'; v_cc := 2000; v_comb(i) := 1;
                    ELSE v_marca := 'Suzuki'; v_modelo := 'Grand Vitara'; v_cc := 2400; v_comb(i) := 1;
                END CASE;
            ELSIF v_r < 0.92 THEN
                v_tipo(i) := 3; v_tanque(i) := rint(200, 300); v_comb(i) := 2; v_uso := 'CARGA';
                CASE rint(1, 5)
                    WHEN 1 THEN v_marca := 'Volvo'; v_modelo := 'FH'; v_cc := 12800;
                    WHEN 2 THEN v_marca := 'Mercedes-Benz'; v_modelo := 'Actros'; v_cc := 11900;
                    WHEN 3 THEN v_marca := 'Hino'; v_modelo := '500'; v_cc := 7700;
                    WHEN 4 THEN v_marca := 'Isuzu'; v_modelo := 'NPR'; v_cc := 5200;
                    ELSE v_marca := 'Foton'; v_modelo := 'Aumark'; v_cc := 3800;
                END CASE;
            ELSE
                v_tipo(i) := 4; v_tanque(i) := rint(9, 16); v_comb(i) := 1;
                CASE rint(1, 4)
                    WHEN 1 THEN v_marca := 'Honda'; v_modelo := 'XR150'; v_cc := 150;
                    WHEN 2 THEN v_marca := 'Yamaha'; v_modelo := 'YBR125'; v_cc := 125;
                    WHEN 3 THEN v_marca := 'Bajaj'; v_modelo := 'Pulsar 180'; v_cc := 180;
                    ELSE v_marca := 'Suzuki'; v_modelo := 'GN125'; v_cc := 125;
                END CASE;
            END IF;

            -- propietario: 1000 con un vehiculo; 10 propietarios con 4 vehiculos mas (concentracion);
            -- el resto, segundos vehiculos de personas al azar
            IF i <= c_personas THEN
                v_duenio(i) := i;
            ELSIF i <= c_personas + 40 THEN
                v_duenio(i) := 900 + MOD(i - c_personas - 1, 10) + 1;
            ELSE
                v_duenio(i) := rint(1, 880);
            END IF;
            -- quien maneja: el dueno; los vehiculos extra de los 10 propietarios los manejan choferes
            v_chofer(i) := CASE WHEN i > c_personas AND i <= c_personas + 40 THEN rint(931, 1000) ELSE v_duenio(i) END;
            v_ciudad(i) := p_ciudad(v_chofer(i));
            v_home(i) := estacion_de(v_ciudad(i));
            -- intensidad de uso: normal 0.6 a 1.2 del consumo del tipo; 2.5% consume mucho mas (RD-09)
            v_factor(i) := CASE WHEN DBMS_RANDOM.VALUE < 0.025 THEN rnd(1.8, 2.6) ELSE rnd(0.6, 1.2) END;

            a1 := rint(2005, 2025); a2 := rint(30, 900); a3 := rint(0, 3800); v_txt := elegir(v_colores);
            INSERT INTO vehiculo (placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color,
                                  id_tipo_vehiculo, id_combustible, capacidad_tanque, uso, fecha_registro)
            VALUES (TO_CHAR(1000 + i) || '-T' || CHR(65 + MOD(i, 26)) || CHR(65 + MOD(TRUNC(i / 26), 26)),
                    'RFID-T' || LPAD(i, 5, '0'), 'TRZ' || LPAD(i, 14, '0'), v_marca, v_modelo, a1,
                    v_cc, v_txt, v_tipo(i), v_comb(i), v_tanque(i), v_uso, v_ini - a2)
            RETURNING id_vehiculo INTO v_id(i);
            INSERT INTO propiedad_vehiculo (id_persona, id_vehiculo, fecha_inicio, documento_respaldo)
            VALUES (p_id(v_duenio(i)), v_id(i), DATE '2015-01-01' + a3, 'RUAT-T-' || LPAD(i, 6, '0'));
        END;
    END LOOP;
    COMMIT;
    DBMS_OUTPUT.PUT_LINE('Estaciones, personas y vehiculos creados');

    -- 5. CARGAS NORMALES ----------------------------------------------------------------
    FOR t IN (SELECT id_tipo_vehiculo, consumo_prom_diario FROM tipo_vehiculo) LOOP
        cons(t.id_tipo_vehiculo) := t.consumo_prom_diario;
    END LOOP;
    FOR i IN 1 .. c_vehiculos LOOP
        v_t := v_ini + rnd(0, 5);
        WHILE v_t < v_hoy LOOP
            v_lit := v_tanque(i) * rnd(0.5, 0.95);
            v_e := CASE WHEN DBMS_RANDOM.VALUE < 0.8 THEN v_home(i) ELSE estacion_de(v_ciudad(i)) END;
            -- los camiones casi no cargan en domingo
            IF v_tipo(i) = 3 AND TO_CHAR(v_t, 'DY', 'NLS_DATE_LANGUAGE=ENGLISH') = 'SUN' THEN
                v_t := v_t + 1;
            END IF;
            evento(momento(TRUNC(v_t)), v_id(i), p_id(v_chofer(i)), v_e, v_comb(i), v_lit, 'VEHICULO', NULL, 'NORMAL');
            -- dias hasta la proxima carga = litros / consumo diario real (minimo 2 dias calendario)
            v_t := TRUNC(v_t) + GREATEST(2, v_lit / (cons(v_tipo(i)) * v_factor(i)) * rnd(0.85, 1.15));
        END LOOP;
    END LOOP;

    -- Bidones normales: 120 personas cargan 1 o 2 bidones cada 2 a 4 semanas
    FOR k IN 1 .. 120 LOOP
        v_tmp := rint(1, c_personas);
        v_e := estacion_de(p_ciudad(v_tmp));
        v_t := v_ini + rint(0, 20);
        WHILE v_t < v_hoy LOOP
            v_r := rint(1, 2);
            evento(momento(TRUNC(v_t)), NULL, p_id(v_tmp), v_e, CASE WHEN DBMS_RANDOM.VALUE < 0.7 THEN 1 ELSE 2 END,
                   v_r * rnd(15, 20), 'BIDON', v_r, 'NORMAL');
            v_t := v_t + rint(14, 28);
        END LOOP;
    END LOOP;
    COMMIT;

    -- 6. CASOS ANOMALOS INYECTADOS --------------------------------------------------------
    -- RD-03 frecuencia: 4 cargas chicas en 10 horas
    FOR k IN 1 .. 25 LOOP
        v_tmp := rint(1, c_vehiculos); v_t := dia_anomalia;
        FOR j IN 0 .. 3 LOOP
            evento(CAST(v_t + (7 + j * 3) / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_home(v_tmp),
                   v_comb(v_tmp), v_tanque(v_tmp) * 0.15, 'VEHICULO', NULL, 'RD-03');
        END LOOP;
    END LOOP;
    -- RD-02 multiples estaciones: 3 estaciones de Cochabamba en 8 horas
    FOR k IN 1 .. 20 LOOP
        LOOP v_tmp := rint(1, c_vehiculos); EXIT WHEN v_ciudad(v_tmp) = 1; END LOOP;
        v_t := dia_anomalia;
        v_e := v_home(v_tmp); v_e2 := estacion_de(1, v_e);
        LOOP v_e3 := estacion_de(1, v_e2); EXIT WHEN v_e3 <> v_e; END LOOP;
        evento(CAST(v_t + 8 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_e, v_comb(v_tmp), v_tanque(v_tmp) * 0.2, 'VEHICULO', NULL, 'RD-02');
        evento(CAST(v_t + 12 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_e2, v_comb(v_tmp), v_tanque(v_tmp) * 0.2, 'VEHICULO', NULL, 'RD-02');
        evento(CAST(v_t + 16 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_e3, v_comb(v_tmp), v_tanque(v_tmp) * 0.2, 'VEHICULO', NULL, 'RD-02');
    END LOOP;
    -- RD-06 una carga mayor al tanque
    FOR k IN 1 .. 20 LOOP
        v_tmp := rint(1, c_vehiculos);
        evento(momento(dia_anomalia), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_home(v_tmp), v_comb(v_tmp),
               v_tanque(v_tmp) * rnd(1.12, 1.3), 'VEHICULO', NULL, 'RD-06');
    END LOOP;
    -- RD-05 desplazamiento imposible: Cochabamba y 90 minutos despues Santa Cruz u Oruro
    FOR k IN 1 .. 15 LOOP
        LOOP v_tmp := rint(1, c_vehiculos); EXIT WHEN v_ciudad(v_tmp) = 1; END LOOP;
        v_t := dia_anomalia;
        evento(CAST(v_t + 9 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_home(v_tmp), v_comb(v_tmp), v_tanque(v_tmp) * 0.3, 'VEHICULO', NULL, 'RD-05');
        evento(CAST(v_t + 10.5 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)),
               estacion_de(CASE WHEN MOD(k, 2) = 0 THEN 3 ELSE 2 END), v_comb(v_tmp), v_tanque(v_tmp) * 0.3, 'VEHICULO', NULL, 'RD-05');
    END LOOP;
    -- RD-01 / RD-04 volumen: dos cargas casi llenas en 6 horas
    FOR k IN 1 .. 20 LOOP
        LOOP v_tmp := rint(1, c_vehiculos); EXIT WHEN v_tipo(v_tmp) IN (1, 2, 4); END LOOP;
        v_t := dia_anomalia;
        evento(CAST(v_t + 8 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_home(v_tmp), v_comb(v_tmp), v_tanque(v_tmp) * 0.9, 'VEHICULO', NULL, 'RD-01');
        evento(CAST(v_t + 14 / 24 AS TIMESTAMP), v_id(v_tmp), p_id(v_chofer(v_tmp)), v_home(v_tmp), v_comb(v_tmp), v_tanque(v_tmp) * 0.9, 'VEHICULO', NULL, 'RD-01');
    END LOOP;
    -- RD-01-PROP concentracion: 3 vehiculos livianos del mismo propietario cargan casi lleno el mismo dia
    FOR k IN 0 .. 9 LOOP
        v_t := dia_anomalia; v_r := 0;
        FOR i IN c_personas + 1 .. c_personas + 40 LOOP
            IF v_duenio(i) = 900 + k + 1 AND v_tipo(i) IN (1, 2) AND v_r < 3 THEN
                evento(CAST(v_t + (8 + v_r * 3) / 24 AS TIMESTAMP), v_id(i), p_id(v_chofer(i)), v_home(i), v_comb(i),
                       v_tanque(i) * 0.95, 'VEHICULO', NULL, 'RD-01-PROP');
                v_r := v_r + 1;
            END IF;
        END LOOP;
    END LOOP;
    -- RD-07 bidones por volumen: 40 L + 35 L el mismo dia
    FOR k IN 1 .. 15 LOOP
        v_tmp := rint(1, c_personas); v_t := dia_anomalia; v_e := estacion_de(p_ciudad(v_tmp));
        evento(CAST(v_t + 9 / 24 AS TIMESTAMP), NULL, p_id(v_tmp), v_e, 1, 40, 'BIDON', 2, 'RD-07');
        evento(CAST(v_t + 15 / 24 AS TIMESTAMP), NULL, p_id(v_tmp), v_e, 1, 35, 'BIDON', 2, 'RD-07');
    END LOOP;
    -- RD-08 bidones por frecuencia: 3 despachos chicos en 12 horas
    FOR k IN 1 .. 10 LOOP
        v_tmp := rint(1, c_personas); v_t := dia_anomalia; v_e := estacion_de(p_ciudad(v_tmp));
        FOR j IN 0 .. 2 LOOP
            evento(CAST(v_t + (8 + j * 5) / 24 AS TIMESTAMP), NULL, p_id(v_tmp), estacion_de(p_ciudad(v_tmp)), 1, 15, 'BIDON', 1, 'RD-08');
        END LOOP;
    END LOOP;
    COMMIT;
    SELECT COUNT(*) INTO v_tmp FROM gen_evento;
    DBMS_OUTPUT.PUT_LINE('Eventos generados: ' || v_tmp);

    -- 7. CARGAS EN ORDEN CRONOLOGICO, CON EL MOTOR DE DETECCION ACTIVO ------------------------
    FOR ev IN (SELECT g.*, ROWNUM AS nro FROM (SELECT * FROM gen_evento ORDER BY fecha_hora) g) LOOP
        IF (ev.id_vehiculo IS NOT NULL AND bloqueado('V' || ev.id_vehiculo, ev.fecha_hora))
           OR bloqueado('P' || ev.id_persona, ev.fecha_hora) THEN
            n_salt := n_salt + 1;     -- vehiculo o persona bloqueados: la estacion no despacha
        ELSE
            v_seq := v_seq + 1;
            INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros,
                               metodo_verificacion, nro_factura, tipo_despacho, cantidad_bidones, id_huella)
            VALUES (ev.id_vehiculo, ev.id_persona, sur(ev.est_idx * 10 + ev.id_comb), e_emp(ev.est_idx), ev.fecha_hora,
                    ev.litros, 'HUELLA', 'F-' || e_cod(ev.est_idx) || '-' || LPAD(v_seq, 7, '0'), ev.tipo,
                    CASE WHEN ev.tipo = 'BIDON' THEN ev.bidones END,
                    h_de(ev.id_persona))
            RETURNING id_carga INTO v_idc;
            n_ins := n_ins + 1;
            SELECT estado INTO v_est FROM carga WHERE id_carga = v_idc;
            IF v_est = 'BLOQUEADA' THEN
                n_bloq := n_bloq + 1;
                v_clave := CASE WHEN ev.tipo = 'BIDON' THEN 'P' || ev.id_persona ELSE 'V' || ev.id_vehiculo END;
                b_carga(v_clave) := v_idc;
                b_sup(v_clave) := e_sup(ev.est_idx);
                IF ev.fecha_hora >= CAST(v_pend AS TIMESTAMP) THEN
                    b_desbloqueo(v_clave) := NULL;      -- reciente: queda pendiente
                    -- la mitad de los recientes ya pidio el desbloqueo desde el portal
                    a1 := rint(2, 20);
                    IF DBMS_RANDOM.VALUE < 0.5 AND ev.fecha_hora + INTERVAL '1' DAY < SYSTIMESTAMP THEN
                        INSERT INTO solicitud_desbloqueo (id_persona, id_alerta, id_vehiculo, fecha_solicitud, justificacion)
                        SELECT ev.id_persona, MIN(a.id_alerta), ev.id_vehiculo, ev.fecha_hora + NUMTODSINTERVAL(a1, 'HOUR'),
                               'Pido revisar el bloqueo, la carga fue para mi trabajo diario.'
                          FROM alerta a WHERE a.id_carga = v_idc;
                        n_sol := n_sol + 1;
                    END IF;
                ELSE
                    b_desbloqueo(v_clave) := ev.fecha_hora + NUMTODSINTERVAL(rnd(12, 96), 'HOUR');
                    v_r := DBMS_RANDOM.VALUE;
                    b_modo(v_clave) := CASE WHEN v_r < 0.35 THEN 1 WHEN v_r < 0.42 THEN 2 WHEN v_r < 0.75 THEN 3 ELSE 4 END;
                    IF b_modo(v_clave) = 2 THEN
                        b_desbloqueo(v_clave) := b_desbloqueo(v_clave) + INTERVAL '3' DAY;
                    END IF;
                END IF;
            END IF;
        END IF;
        IF MOD(ev.nro, 2000) = 0 THEN
            COMMIT;
        END IF;
    END LOOP;
    COMMIT;

    -- bloqueos antiguos que vencieron sin otra carga despues: el supervisor ya los reviso
    v_clave := b_desbloqueo.FIRST;
    WHILE v_clave IS NOT NULL LOOP
        DECLARE v_sig VARCHAR2(20) := b_desbloqueo.NEXT(v_clave);
        BEGIN
            IF b_desbloqueo(v_clave) IS NOT NULL AND b_desbloqueo(v_clave) < SYSTIMESTAMP THEN
                resolver(v_clave);
            END IF;
            v_clave := v_sig;
        END;
    END LOOP;
    COMMIT;

    -- 8. REGLA RD-09 POR LOTES (consumo de 30 dias sobre el 150% de lo esperado) ---------------
    pr_generar_alertas_exceso(v_hoy, v_rd09);
    COMMIT;

    -- 9. RECEPCIONES DE COMBUSTIBLE Y CONTEO FISICO --------------------------------------------
    FOR n IN 1 .. 17 LOOP
        FOR cb IN 1 .. 3 LOOP
            DECLARE
                v_saldo NUMBER := CASE cb WHEN 3 THEN 8000 ELSE 30000 END;
                v_desp  NUMBER;
                v_mes   DATE := TRUNC(v_ini, 'MM');
                v_perd  NUMBER := CASE WHEN n IN (5, 14) AND cb = 1 THEN 0.03 ELSE rnd(0.001, 0.006) END;
            BEGIN
                INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro)
                VALUES (e_id(n), cb, CAST(v_ini - 1 + 6 / 24 AS TIMESTAMP), v_saldo,
                        'SI-' || e_cod(n) || '-' || cb, NULL, 'SALDO_INICIAL');
                WHILE v_mes < v_hoy LOOP
                    SELECT NVL(SUM(c.cantidad_litros), 0) INTO v_desp
                      FROM carga c WHERE c.id_surtidor = sur(n * 10 + cb) AND c.estado = 'VALIDA'
                       AND c.fecha_hora >= CAST(v_mes AS TIMESTAMP) AND c.fecha_hora < CAST(ADD_MONTHS(v_mes, 1) AS TIMESTAMP);
                    a1 := ROUND(v_desp * rnd(0.97, 1.06), -2); a2 := rint(1000, 9999);
                    IF v_desp > 0 THEN
                        INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro)
                        VALUES (e_id(n), cb, CAST(GREATEST(v_mes, v_ini) + 5 / 24 AS TIMESTAMP), a1,
                                'G-' || e_cod(n) || '-' || cb || '-' || TO_CHAR(v_mes, 'YYYYMM'),
                                TO_CHAR(a2) || '-CIS', 'RECEPCION');
                    END IF;
                    v_mes := ADD_MONTHS(v_mes, 1);
                END LOOP;
                -- conteo fisico de ayer: saldo teorico menos una merma (2 estaciones con faltante del 3%)
                SELECT SUM(CASE WHEN tipo_registro IN ('SALDO_INICIAL', 'RECEPCION') THEN cantidad_litros ELSE 0 END)
                  INTO v_saldo FROM recepcion_combustible WHERE id_estacion = e_id(n) AND id_combustible = cb;
                SELECT NVL(SUM(cantidad_litros), 0) INTO v_desp FROM carga
                 WHERE id_surtidor = sur(n * 10 + cb) AND estado = 'VALIDA';
                INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro)
                VALUES (e_id(n), cb, CAST(v_hoy - 1 + 22 / 24 AS TIMESTAMP),
                        GREATEST(ROUND(v_saldo - v_desp - v_desp * v_perd), 0),
                        'CF-' || e_cod(n) || '-' || cb, NULL, 'CONTEO_FISICO');
            END;
        END LOOP;
    END LOOP;
    COMMIT;

    DBMS_OUTPUT.PUT_LINE('Cargas insertadas: ' || n_ins || ' | bloqueadas por el motor: ' || n_bloq ||
                         ' | no despachadas por bloqueo vigente: ' || n_salt || ' | solicitudes: ' || n_sol ||
                         ' | alertas RD-09: ' || v_rd09);
EXCEPTION
    WHEN OTHERS THEN
        ROLLBACK;
        pkg_contexto.g_motor := FALSE;
        pkg_contexto.g_fecha_evento := NULL;
        pkg_contexto.g_observacion := NULL;
        RAISE;
END;
/

DROP TABLE gen_evento PURGE;

-- Estadisticas del optimizador y resumen materializado al dia
EXEC DBMS_STATS.GATHER_SCHEMA_STATS(USER, cascade => TRUE);
EXEC pr_refrescar_resumen;
