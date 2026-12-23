-- Cambio respecto al documento: se agrega CONNECT al inicio.
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN
COLUMN object_name FORMAT A35

-- ============================================================================
-- FASE 4: VERIFICACIÓN PL/SQL, VISTAS ANALÍTICAS, ENMASCARAMIENTO Y PERMISOS
-- Ejecutar conectado como: TRAZIA_OWNER (Con delimitador ; normal)
-- ============================================================================

-- 1. VERIFICAR QUE TODOS LOS OBJETOS PL/SQL ESTÉN VÁLIDOS
SELECT object_name, object_type, status
  FROM user_objects
 WHERE object_type IN ('FUNCTION', 'TRIGGER')
 ORDER BY object_type, object_name;

-- 2. VISTA DE ENMASCARAMIENTO DE DATOS SENSIBLES (PII - Seguridad)
CREATE OR REPLACE VIEW vw_persona_enmascarada AS
SELECT id_persona,
       SUBSTR(ci, 1, 2) || '****' || SUBSTR(ci, -2) AS ci_enmascarado,
       expedido,
       nombres,
       apellido_paterno,
       SUBSTR(apellido_materno, 1, 1) || '.' AS inicial_materno,
       CASE WHEN telefono IS NOT NULL THEN '****' || SUBSTR(telefono, -4) ELSE NULL END AS telefono_enmascarado,
       id_municipio,
       estado
  FROM persona;

-- 3. VISTA ANALÍTICA: SUBVENCIÓN POR ESTACIÓN Y COMBUSTIBLE (RF-13)
CREATE OR REPLACE VIEW vw_resumen_subvencion_estacion AS
SELECT e.codigo_anh,
       e.nombre AS estacion,
       m.departamento,
       m.nombre AS municipio,
       cb.nombre AS combustible,
       COUNT(c.id_carga) AS total_cargas_validas,
       NVL(SUM(c.cantidad_litros), 0) AS total_litros_despachados,
       NVL(SUM(c.cantidad_litros * sc.precio_venta), 0) AS monto_cobrado_bs,
       NVL(SUM(c.cantidad_litros * sc.monto_subvencion), 0) AS monto_subvencionado_bs
  FROM carga c
  JOIN surtidor s ON s.id_surtidor = c.id_surtidor
  JOIN estacion e ON e.id_estacion = s.id_estacion
  JOIN municipio m ON m.id_municipio = e.id_municipio
  JOIN combustible cb ON cb.id_combustible = s.id_combustible
  JOIN subvencion_combustible sc ON sc.id_subvencion = c.id_subvencion
 WHERE c.estado = 'VALIDA'
 GROUP BY e.codigo_anh, e.nombre, m.departamento, m.nombre, cb.nombre;

-- 4. VISTA OPERATIVA: ALERTAS ACTIVAS CON CONTEXTO DE VEHÍCULO Y REGLA
CREATE OR REPLACE VIEW vw_alertas_detalle AS
SELECT a.id_alerta,
       a.fecha_hora AS fecha_alerta,
       ta.nivel_riesgo,
       rd.codigo AS codigo_regla,
       rd.nombre AS regla,
       NVL(v.placa, 'BIDONES') AS placa,
       NVL(tv.nombre, 'BIDON') AS tipo_vehiculo,
       p.ci || '-' || p.expedido AS ci_conductor,
       p.nombres || ' ' || p.apellido_paterno AS conductor,
       e.nombre AS estacion,
       c.cantidad_litros,
       a.valor_detectado,
       a.valor_umbral,
       a.estado AS estado_alerta,
       a.observacion
  FROM alerta a
  JOIN regla_deteccion rd ON rd.id_regla = a.id_regla
  JOIN tipo_alerta ta ON ta.id_tipo_alerta = rd.id_tipo_alerta
  JOIN carga c ON c.id_carga = a.id_carga
  LEFT JOIN vehiculo v ON v.id_vehiculo = c.id_vehiculo
  LEFT JOIN tipo_vehiculo tv ON tv.id_tipo_vehiculo = v.id_tipo_vehiculo
  JOIN persona p ON p.id_persona = c.id_persona
  JOIN surtidor s ON s.id_surtidor = c.id_surtidor
  JOIN estacion e ON e.id_estacion = s.id_estacion;

-- 5. VISTA DE BALANCE DE INVENTARIO POR ESTACIÓN (Conciliación Recepciones vs Cargas)
CREATE OR REPLACE VIEW vw_balance_inventario_estacion AS
SELECT e.id_estacion,
       e.codigo_anh,
       e.nombre AS estacion,
       cb.nombre AS combustible,
       NVL(rec.total_recibido, 0) AS litros_ingresados,
       NVL(desp.total_despachado, 0) AS litros_despachados,
       (NVL(rec.total_recibido, 0) - NVL(desp.total_despachado, 0)) AS saldo_teorico_litros
  FROM estacion e
  CROSS JOIN combustible cb
  LEFT JOIN (
      SELECT id_estacion, id_combustible, SUM(cantidad_litros) AS total_recibido
        FROM recepcion_combustible
       GROUP BY id_estacion, id_combustible
  ) rec ON rec.id_estacion = e.id_estacion AND rec.id_combustible = cb.id_combustible
  LEFT JOIN (
      SELECT s.id_estacion, s.id_combustible, SUM(c.cantidad_litros) AS total_despachado
        FROM carga c
        JOIN surtidor s ON s.id_surtidor = c.id_surtidor
       WHERE c.estado = 'VALIDA'
       GROUP BY s.id_estacion, s.id_combustible
  ) desp ON desp.id_estacion = e.id_estacion AND desp.id_combustible = cb.id_combustible
 WHERE rec.total_recibido IS NOT NULL OR desp.total_despachado IS NOT NULL;

-- 6. PERFIL DEL FUNCIONARIO CONECTADO (la web lo lee al iniciar sesion)
CREATE OR REPLACE VIEW vw_mi_perfil AS
SELECT f.id_funcionario, f.usuario, f.rol, f.id_estacion, e.nombre AS estacion,
       p.nombres || ' ' || p.apellido_paterno AS nombre, f.cargo
  FROM funcionario f
  JOIN persona p ON p.id_persona = f.id_persona
  LEFT JOIN estacion e ON e.id_estacion = f.id_estacion
 WHERE f.usuario = SYS_CONTEXT('USERENV', 'SESSION_USER') AND f.estado = 'ACTIVO';

-- ============================================================================
-- 7. PERMISOS: SOLO 5 ROLES (minimo privilegio, RS-02 y RS-05)
--    Las cargas, alertas, bloqueos, solicitudes y cuentas se escriben SOLO con los
--    paquetes; ningun rol tiene INSERT/UPDATE/DELETE directo sobre CARGA, ALERTA,
--    HISTORIAL, FUNCIONARIO ni SOLICITUD_DESBLOQUEO.
-- ============================================================================
DECLARE
    PROCEDURE g (p_priv VARCHAR2, p_obj VARCHAR2, p_roles VARCHAR2) IS
    BEGIN
        EXECUTE IMMEDIATE 'GRANT ' || p_priv || ' ON ' || p_obj || ' TO ' || p_roles;
    END;
BEGIN
    -- Todos los roles internos ven su perfil y los catalogos
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'vw_mi_perfil', 'municipio', 'combustible', 'tipo_vehiculo', 'tipo_alerta', 'estacion',
                'surtidor', 'subvencion_combustible', 'regla_deteccion', 'vw_alertas_detalle',
                'vw_resumen_subvencion_estacion', 'vw_balance_inventario_estacion'))) LOOP
        g('SELECT', t.obj, 'ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA');
    END LOOP;

    -- Datos operativos con datos personales: no para AUDITORIA (ella usa vistas enmascaradas)
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'persona', 'vehiculo', 'propiedad_vehiculo', 'huella_digital'))) LOOP
        g('SELECT', t.obj, 'ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    END LOOP;

    -- Cargas, alertas, recepciones y solicitudes: lectura para todos
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'carga', 'alerta', 'recepcion_combustible', 'solicitud_desbloqueo'))) LOOP
        g('SELECT', t.obj, 'ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA');
    END LOOP;

    -- Funcionarios e historial: supervision, auditoria y DBA
    g('SELECT', 'funcionario', 'ROL_SUPERVISOR, ROL_AUDITORIA, ROL_DBA_TRAZIA');
    g('SELECT', 'historial', 'ROL_AUDITORIA, ROL_DBA_TRAZIA, ROL_SUPERVISOR');
    g('SELECT', 'vw_persona_enmascarada', 'ROL_AUDITORIA, ROL_EMPLEADO, ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');

    -- ESTACION: registra personas, vehiculos, propiedad y recepciones de su estacion.
    -- El estado (bloqueos) NO esta en la lista de columnas: solo pkg_supervision lo cambia.
    g('INSERT', 'persona', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('UPDATE (nombres, apellido_paterno, apellido_materno, telefono, email, direccion, id_municipio)', 'persona',
      'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('INSERT', 'vehiculo', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('UPDATE (codigo_rfid, color, uso, capacidad_tanque)', 'vehiculo', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('INSERT', 'propiedad_vehiculo', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('UPDATE (fecha_fin)', 'propiedad_vehiculo', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('INSERT', 'recepcion_combustible', 'ROL_ESTACION, ROL_DBA_TRAZIA');

    -- DBA de TRAZIA: catalogos, red de estaciones, subvenciones y reglas
    FOR t IN (SELECT column_value AS obj FROM TABLE(sys.odcivarchar2list(
                'municipio', 'combustible', 'tipo_vehiculo', 'tipo_alerta', 'estacion', 'surtidor',
                'subvencion_combustible', 'regla_deteccion'))) LOOP
        g('INSERT, UPDATE', t.obj, 'ROL_DBA_TRAZIA');
    END LOOP;

    -- Paquetes
    g('EXECUTE', 'pkg_operacion', 'ROL_EMPLEADO, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('EXECUTE', 'pkg_registro', 'ROL_ESTACION, ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('EXECUTE', 'pkg_supervision', 'ROL_SUPERVISOR, ROL_DBA_TRAZIA');
    g('EXECUTE', 'pkg_admin', 'ROL_DBA_TRAZIA');
    -- Portal del usuario: la cuenta TRAZIA_PORTAL SOLO puede ejecutar pkg_portal
    g('EXECUTE', 'pkg_portal', 'TRAZIA_PORTAL');
END;
/
