-- ============================================================================
-- VALIDACION DE LOS DATOS GENERADOS (conteos minimos e integridad)
-- Si un minimo o una regla de integridad no se cumple, se detiene con error.
-- ============================================================================
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN
SET SERVEROUTPUT ON

PROMPT == Conteos ==
COLUMN tabla FORMAT A24
SELECT 'persona' AS tabla, COUNT(*) AS filas FROM persona UNION ALL
SELECT 'vehiculo', COUNT(*) FROM vehiculo UNION ALL
SELECT 'propiedad_vehiculo', COUNT(*) FROM propiedad_vehiculo UNION ALL
SELECT 'huella_digital', COUNT(*) FROM huella_digital UNION ALL
SELECT 'estacion', COUNT(*) FROM estacion UNION ALL
SELECT 'surtidor', COUNT(*) FROM surtidor UNION ALL
SELECT 'funcionario', COUNT(*) FROM funcionario UNION ALL
SELECT 'carga', COUNT(*) FROM carga UNION ALL
SELECT 'alerta', COUNT(*) FROM alerta UNION ALL
SELECT 'solicitud_desbloqueo', COUNT(*) FROM solicitud_desbloqueo UNION ALL
SELECT 'recepcion_combustible', COUNT(*) FROM recepcion_combustible UNION ALL
SELECT 'historial', COUNT(*) FROM historial;

PROMPT == Meses de historia y estados ==
SELECT TO_CHAR(MIN(fecha_hora), 'YYYY-MM-DD') AS primera_carga, TO_CHAR(MAX(fecha_hora), 'YYYY-MM-DD') AS ultima_carga,
       ROUND(MONTHS_BETWEEN(MAX(CAST(fecha_hora AS DATE)), MIN(CAST(fecha_hora AS DATE))), 1) AS meses
  FROM carga;
SELECT estado, tipo_despacho, COUNT(*) AS cargas FROM carga GROUP BY estado, tipo_despacho ORDER BY 1, 2;
COLUMN codigo FORMAT A11
SELECT rd.codigo, a.estado, COUNT(*) AS alertas FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
 GROUP BY rd.codigo, a.estado ORDER BY 1, 2;

DECLARE
    v NUMBER;
    PROCEDURE exigir (p_nombre VARCHAR2, p_valor NUMBER, p_min NUMBER) IS
    BEGIN
        IF p_valor < p_min THEN
            RAISE_APPLICATION_ERROR(-20950, 'VALIDACION FALLIDA: ' || p_nombre || ' = ' || p_valor || ' (minimo ' || p_min || ')');
        END IF;
        DBMS_OUTPUT.PUT_LINE('OK  ' || RPAD(p_nombre, 45) || p_valor);
    END;
    PROCEDURE cero (p_nombre VARCHAR2, p_valor NUMBER) IS
    BEGIN
        IF p_valor <> 0 THEN
            RAISE_APPLICATION_ERROR(-20951, 'VALIDACION FALLIDA: ' || p_nombre || ' = ' || p_valor || ' (debe ser 0)');
        END IF;
        DBMS_OUTPUT.PUT_LINE('OK  ' || RPAD(p_nombre, 45) || '0');
    END;
BEGIN
    DBMS_OUTPUT.PUT_LINE('== Minimos del proyecto ==');
    SELECT COUNT(*) INTO v FROM persona;  exigir('personas (usuarios)', v, 1000);
    SELECT COUNT(*) INTO v FROM vehiculo; exigir('vehiculos', v, 1500);
    SELECT COUNT(*) INTO v FROM estacion; exigir('estaciones', v, 20);
    SELECT COUNT(*) INTO v FROM carga;    exigir('cargas', v, 50000);
    SELECT ROUND(MONTHS_BETWEEN(MAX(CAST(fecha_hora AS DATE)), MIN(CAST(fecha_hora AS DATE)))) INTO v FROM carga;
    exigir('meses de historia', v, 6);
    SELECT COUNT(DISTINCT rd.codigo) INTO v FROM alerta a JOIN regla_deteccion rd ON rd.id_regla = a.id_regla;
    exigir('reglas distintas con alertas (casos anomalos)', v, 8);

    DBMS_OUTPUT.PUT_LINE('== Integridad ==');
    SELECT COUNT(*) INTO v FROM carga WHERE metodo_verificacion <> 'HUELLA' OR id_huella IS NULL;
    cero('cargas sin huella', v);
    SELECT COUNT(*) INTO v FROM carga c JOIN huella_digital h ON h.id_huella = c.id_huella WHERE h.id_persona <> c.id_persona;
    cero('cargas con huella de otra persona', v);
    SELECT COUNT(*) INTO v FROM carga c WHERE c.estado = 'BLOQUEADA' AND NOT EXISTS (SELECT 1 FROM alerta a WHERE a.id_carga = c.id_carga);
    cero('cargas bloqueadas sin alerta', v);
    SELECT COUNT(*) INTO v FROM carga c JOIN surtidor s ON s.id_surtidor = c.id_surtidor JOIN vehiculo ve ON ve.id_vehiculo = c.id_vehiculo
     WHERE ve.id_combustible <> s.id_combustible;
    cero('cargas con combustible distinto al del vehiculo', v);
    SELECT COUNT(*) INTO v FROM carga c JOIN funcionario f ON f.id_funcionario = c.id_funcionario
      JOIN surtidor s ON s.id_surtidor = c.id_surtidor
     WHERE f.rol = 'EMPLEADO' AND f.id_estacion <> s.id_estacion;
    cero('cargas registradas por empleado de otra estacion', v);
    SELECT COUNT(*) INTO v FROM vehiculo ve WHERE NOT EXISTS
        (SELECT 1 FROM propiedad_vehiculo p WHERE p.id_vehiculo = ve.id_vehiculo AND p.fecha_fin IS NULL);
    cero('vehiculos sin propietario vigente', v);
    SELECT COUNT(*) INTO v FROM vehiculo ve WHERE ve.estado = 'BLOQUEADO' AND NOT EXISTS
        (SELECT 1 FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
          WHERE c.id_vehiculo = ve.id_vehiculo AND a.estado IN ('PENDIENTE', 'EN_REVISION'));
    cero('vehiculos bloqueados sin alerta pendiente', v);
    SELECT COUNT(*) INTO v FROM alerta WHERE estado IN ('ATENDIDA', 'DESCARTADA')
       AND (id_funcionario_revisor IS NULL OR fecha_revision IS NULL OR fecha_revision < fecha_hora);
    cero('alertas cerradas sin revisor o con fecha invalida', v);
    SELECT COUNT(*) INTO v FROM solicitud_desbloqueo WHERE fecha_resolucion < fecha_solicitud;
    cero('solicitudes resueltas antes de pedirse', v);
    SELECT COUNT(*) INTO v FROM (SELECT ci FROM persona GROUP BY ci, complemento HAVING COUNT(*) > 1);
    cero('CI repetidos', v);
    SELECT COUNT(*) INTO v FROM user_objects WHERE status <> 'VALID';
    cero('objetos del esquema invalidos', v);
    DBMS_OUTPUT.PUT_LINE('VALIDACION DE DATOS: OK');
END;
/
