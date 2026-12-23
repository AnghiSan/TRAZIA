-- ============================================================================
-- DATOS BASE DE TRAZIA (catalogos, reglas, 3 estaciones de demostracion y personal)
-- PERSONAL (cuentas de Oracle; la clave de prueba es DEMO_PWD del archivo .env, nunca se escribe aqui):
--   ADMIN_BD (DBA)   AUDITOR1 (AUDITORIA)
--   SUP_SOPOCACHI / SUP_CEJA / SUP_EQUIPETROL   supervisores, uno por estacion
--   EST_SOPOCACHI / EST_CEJA / EST_EQUIPETROL   cuentas de estacion
--   EMP_SOPOCACHI / EMP_CEJA / EMP_EQUIPETROL   empleados (playeros)
-- PORTAL DEL USUARIO: correo, celular o CI + la clave PORTAL_DEMO_PWD del archivo .env
-- Todos los nombres, CI, telefonos y correos son FICTICIOS (dominio reservado .test).
-- HUELLA DE PRUEBA de cada persona: el texto HUELLA-<CI>  (ej. HUELLA-4876512)
-- ============================================================================
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN
SET SERVEROUTPUT ON

-- Catalogos
INSERT INTO municipio (id_municipio, nombre, departamento) VALUES (1, 'La Paz', 'La Paz');
INSERT INTO municipio (id_municipio, nombre, departamento) VALUES (2, 'El Alto', 'La Paz');
INSERT INTO municipio (id_municipio, nombre, departamento) VALUES (3, 'Santa Cruz de la Sierra', 'Santa Cruz');
INSERT INTO municipio (id_municipio, nombre, departamento) VALUES (4, 'Cochabamba', 'Cochabamba');

INSERT INTO combustible (id_combustible, codigo, nombre, octanaje, descripcion) VALUES (1, 'GE', 'Gasolina Especial', 85, 'Gasolina subvencionada');
INSERT INTO combustible (id_combustible, codigo, nombre, octanaje, descripcion) VALUES (2, 'DO', 'Diesel Oil', NULL, 'Diesel subvencionado');
INSERT INTO combustible (id_combustible, codigo, nombre, octanaje, descripcion) VALUES (3, 'GP', 'Gasolina Premium', 95, 'Gasolina de alto octanaje');

INSERT INTO tipo_vehiculo (id_tipo_vehiculo, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion) VALUES (1, 'AUTOMOVIL', 8, 2, 60, 'Vehiculo liviano particular');
INSERT INTO tipo_vehiculo (id_tipo_vehiculo, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion) VALUES (2, 'CAMIONETA', 12, 2, 90, 'Camioneta o vagoneta');
INSERT INTO tipo_vehiculo (id_tipo_vehiculo, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion) VALUES (3, 'CAMION', 45, 3, 300, 'Transporte pesado');
INSERT INTO tipo_vehiculo (id_tipo_vehiculo, nombre, consumo_prom_diario, cargas_semana_normal, volumen_max_diario, descripcion) VALUES (4, 'MOTOCICLETA', 2, 2, 15, 'Motocicleta');

INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (1, 'VOL_EXCESO', 'Volumen excesivo', 'Litros acumulados sobre el limite', 'ALTO');
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (2, 'MULTI_EST', 'Multiples estaciones', 'Cargas en varias estaciones en poco tiempo', 'MEDIO');
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (3, 'FRECUENCIA', 'Frecuencia anormal', 'Demasiadas cargas en la ventana', 'MEDIO');
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (4, 'CAPACIDAD', 'Supera capacidad del tanque', 'Litros mayores a la capacidad del tanque', 'ALTO');
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (5, 'GEO_IMPOS', 'Desplazamiento imposible', 'Velocidad entre estaciones no realista', 'CRITICO');

-- Reglas del motor de deteccion
-- OJO: fecha_inicio explicita. Con el DEFAULT SYSDATE la regla no aplica a cargas del mismo dia
-- (el trigger compara TRUNC(fecha_carga) >= fecha_inicio, y SYSDATE tiene hora).
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (1, 'RD-01', 'Volumen diario por vehiculo', 'Litros en 24h sobre el 100% del volumen maximo diario de su tipo de vehiculo (+5% de margen)', 1, 'VEHICULO', 'LITROS', 100, 24, 5, 1, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (2, 'RD-02', 'Multiples estaciones', 'Mas de 2 estaciones distintas en 24h', 2, 'VEHICULO', 'ESTACIONES', 2, 24, 0, 2, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (3, 'RD-03', 'Frecuencia de cargas', 'Mas de 3 cargas en 24h', 3, 'VEHICULO', 'CARGAS', 3, 24, 0, 2, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (4, 'RD-04', 'Porcentaje de tanque acumulado', 'Litros en 24h mayores a 150% del tanque', 4, 'VEHICULO', 'PCT_TANQUE', 150, 24, 0, 1, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (5, 'RD-05', 'Desplazamiento imposible', 'Velocidad entre cargas mayor a 120 km/h', 5, 'VEHICULO', 'KM_H', 120, 24, 0, 1, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (6, 'RD-06', 'Carga mayor al tanque', 'Una sola carga mayor a la capacidad del tanque', 4, 'VEHICULO', 'PCT_CARGA', 100, 1, 5, 1, DATE '2026-01-01');
-- Regla por propietario (RF-16): suma los litros de TODOS los vehiculos del mismo dueno en 24h (escenario E-08)
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (7, 'RD-01-PROP', 'Volumen diario por propietario', 'Litros en 24h de todos los vehiculos de un mismo propietario sobre 120 L (o el maximo diario de su vehiculo mas grande, si es mayor)', 1, 'PROPIETARIO', 'RD-01', 120, 24, 0, 1, DATE '2026-01-01');
-- Reglas de bidones (RF-16): por persona, porque el bidon no tiene placa
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (6, 'BIDON_EXCESO', 'Exceso en bidones', 'Despacho en bidones sobre el limite', 'ALTO');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (8, 'RD-07', 'Volumen en bidones por persona', 'Litros en bidones de una persona en 24h sobre el limite', 6, 'PROPIETARIO', 'LITROS_BIDON', 60, 24, 0, 1, DATE '2026-01-01');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (9, 'RD-08', 'Frecuencia de bidones', 'Mas de 2 despachos en bidones en 24h', 3, 'PROPIETARIO', 'CARGAS_BIDON', 2, 24, 0, 2, DATE '2026-01-01');
-- RD-09 (regla por lotes, no la evalua el trigger): consumo de los ultimos 30 dias mayor al 150%
-- de lo esperado para el tipo de vehiculo. La ejecuta pr_generar_alertas_exceso (05_analitica.sql).
INSERT INTO tipo_alerta (id_tipo_alerta, codigo, nombre, descripcion, nivel_riesgo) VALUES (7, 'CONSUMO_EXC', 'Consumo sobre lo esperado', 'Consumo real del periodo muy superior al esperado para el tipo de vehiculo', 'ALTO');
INSERT INTO regla_deteccion (id_regla, codigo, nombre, descripcion, id_tipo_alerta, ambito, parametro, valor_umbral, ventana_horas, margen_error_pct, prioridad, fecha_inicio)
VALUES (10, 'RD-09', 'Consumo sostenido sobre lo esperado', 'Litros de los ultimos 30 dias mayores al 150% del consumo esperado del tipo de vehiculo (proceso por lotes)', 7, 'VEHICULO', 'PCT_ESPERADO', 150, 720, 0, 2, DATE '2026-01-01');

-- Personas: usuarios (conductores y duenios) y personal
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (1, '4876512', 'LP', 'Juan Carlos', 'Mamani', 'Quispe', DATE '1985-04-12', '71234567', 'jmamani1@trazia.test', 'Av. 6 de Agosto 123', 1);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (2, '6543210', 'SC', 'Maria Fernanda', 'Rojas', 'Suarez', DATE '1990-09-30', '76543210', 'mrojas2@trazia.test', 'Calle Libertad 45', 3);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (3, '3322114', 'CB', 'Luis Alberto', 'Vargas', 'Mendoza', DATE '1978-01-20', '70011223', 'lvargas3@trazia.test', 'Av. Blanco Galindo km 3', 4);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (4, '5566778', 'LP', 'Ana Lucia', 'Choque', 'Condori', DATE '1995-06-05', '79988776', 'achoque4@trazia.test', 'Zona 16 de Julio', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (5, '7788990', 'LP', 'Patricia', 'Gutierrez', 'Mendez', DATE '1992-11-15', '71112233', 'pgutierrez5@trazia.test', 'Sopocachi', 1);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (6, '8899001', 'LP', 'Pedro', 'Flores', 'Ticona', DATE '1988-03-02', '72223344', 'pflores6@trazia.test', 'Villa Adela', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (7, '9900112', 'LP', 'Rosa', 'Quispe', 'Apaza', DATE '1979-08-21', '73334455', 'rquispe7@trazia.test', 'Rio Seco', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (8, '4455667', 'LP', 'Mario', 'Huanca', 'Loza', DATE '1983-02-14', '74445566', 'mhuanca8@trazia.test', 'Ciudad Satelite', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (9, '6677889', 'SC', 'Sofia', 'Paz', 'Roca', DATE '1991-12-01', '75556677', 'spaz9@trazia.test', 'Equipetrol Norte', 3);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (10, '5544332', 'LP', 'Jose', 'Limachi', 'Mamani', DATE '1998-05-19', '76667788', 'jlimachi10@trazia.test', 'San Pedro', 1);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (11, '6655443', 'LP', 'Ruth', 'Mendoza', 'Callisaya', DATE '1996-07-07', '77778899', 'rmendoza11@trazia.test', 'Villa Dolores', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (12, '7766554', 'SC', 'Diego', 'Arteaga', 'Suarez', DATE '1997-10-10', '78889900', 'darteaga12@trazia.test', 'Plan 3000', 3);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (13, '3344556', 'CB', 'Carlos', 'Zenteno', 'Rojas', DATE '1980-04-04', '70102030', 'czenteno13@trazia.test', 'Queru Queru', 4);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (14, '8877665', 'LP', 'Elena', 'Rios', 'Pinto', DATE '1987-09-09', '70203040', 'erios14@trazia.test', 'Sopocachi', 1);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (15, '9988776', 'LP', 'Hugo', 'Torrez', 'Vino', DATE '1984-11-30', '70304050', 'htorrez15@trazia.test', 'Ceja', 2);
INSERT INTO persona (id_persona, ci, expedido, nombres, apellido_paterno, apellido_materno, fecha_nacimiento, telefono, email, direccion, id_municipio) VALUES (16, '1122334', 'SC', 'Laura', 'Vaca', 'Justiniano', DATE '1993-01-25', '70405060', 'lvaca16@trazia.test', 'Equipetrol', 3);

-- Huellas (RN-17: solo el hash SHA-256). La huella de prueba de cada persona es HUELLA-<CI>
INSERT INTO huella_digital (id_persona, dedo, plantilla_hash, calidad)
SELECT id_persona, 'INDICE_DER', LOWER(RAWTOHEX(STANDARD_HASH('HUELLA-' || ci, 'SHA256'))), 90 FROM persona;

-- Vehiculos y propietarios (Juan tiene dos vehiculos: escenario E-08)
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (1, '2345-ABC', 'RFID-0001', '9BWZZZ377VT004251', 'Toyota', 'Corolla', 2018, 1800, 'Blanco', 1, 1, 50);
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (2, '4567-DEF', 'RFID-0002', 'JTFDE626000123456', 'Toyota', 'Hilux', 2020, 2800, 'Plata', 2, 2, 80);
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (3, '1122-GHI', NULL, 'KMHCT41DAEU567890', 'Hyundai', 'Accent', 2015, 1400, 'Rojo', 1, 1, 45);
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (4, '3456-JKL', 'RFID-0004', '1HGCM82633A004352', 'Nissan', 'Sentra', 2019, 1600, 'Gris', 1, 1, 70);
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (5, '5678-MNO', 'RFID-0005', 'MR0FZ29G301234567', 'Mitsubishi', 'L200', 2021, 2400, 'Negro', 2, 2, 80);
INSERT INTO vehiculo (id_vehiculo, placa, codigo_rfid, nro_chasis, marca, modelo, anio, cilindrada, color, id_tipo_vehiculo, id_combustible, capacidad_tanque) VALUES (6, '7788-PQR', NULL, 'JH2KD0811LK000123', 'Honda', 'XR150', 2022, 150, 'Rojo', 4, 1, 12);

INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (1, 1, 1, DATE '2020-01-15', 'RUAT-2020-0001');
INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (2, 2, 2, DATE '2021-03-10', 'RUAT-2021-0002');
INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (3, 3, 3, DATE '2019-07-01', 'RUAT-2019-0003');
INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (4, 1, 4, DATE '2022-05-20', 'RUAT-2022-0004');
INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (5, 4, 5, DATE '2023-02-11', 'RUAT-2023-0005');
INSERT INTO propiedad_vehiculo (id_propiedad, id_persona, id_vehiculo, fecha_inicio, documento_respaldo) VALUES (6, 6, 6, DATE '2024-08-03', 'RUAT-2024-0006');

-- Estaciones y surtidores
INSERT INTO estacion (id_estacion, codigo_anh, nombre, razon_social, nit, direccion, id_municipio, latitud, longitud, telefono)
VALUES (1, 'ANH-LPZ-001', 'Estacion Sopocachi', 'Combustibles Andinos SRL', '1020304050', 'Av. 20 de Octubre 2100', 1, -16.510000, -68.125000, '2412345');
INSERT INTO estacion (id_estacion, codigo_anh, nombre, razon_social, nit, direccion, id_municipio, latitud, longitud, telefono)
VALUES (2, 'ANH-EAL-001', 'Estacion Ceja', 'Servicios El Alto SA', '2030405060', 'Av. Juan Pablo II 500', 2, -16.505000, -68.163000, '2823456');
INSERT INTO estacion (id_estacion, codigo_anh, nombre, razon_social, nit, direccion, id_municipio, latitud, longitud, telefono)
VALUES (3, 'ANH-SCZ-001', 'Estacion Equipetrol', 'Oriente Energia SRL', '3040506070', 'Av. San Martin 800', 3, -17.766000, -63.196000, '3345678');

INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (1, 1, 1, 'A', 1, 'SRT-LPZ-001A');
INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (2, 1, 1, 'B', 2, 'SRT-LPZ-001B');
INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (3, 2, 1, 'A', 1, 'SRT-EAL-001A');
INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (4, 2, 1, 'B', 2, 'SRT-EAL-001B');
INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (5, 3, 1, 'A', 1, 'SRT-SCZ-001A');
INSERT INTO surtidor (id_surtidor, id_estacion, numero, lado, id_combustible, nro_serie) VALUES (6, 3, 1, 'B', 2, 'SRT-SCZ-001B');

-- Subvenciones vigentes (precios referenciales)
INSERT INTO subvencion_combustible (id_subvencion, id_combustible, fecha_inicio, segmento, precio_internacional, precio_venta, cupo_mensual_litros, decreto_referencia)
VALUES (1, 1, DATE '2026-01-01', 'GENERAL', 7.50, 3.74, 400, 'DS-0001/2026');
INSERT INTO subvencion_combustible (id_subvencion, id_combustible, fecha_inicio, segmento, precio_internacional, precio_venta, cupo_mensual_litros, decreto_referencia)
VALUES (2, 2, DATE '2026-01-01', 'GENERAL', 8.80, 3.72, 1500, 'DS-0001/2026');
INSERT INTO subvencion_combustible (id_subvencion, id_combustible, fecha_inicio, segmento, precio_internacional, precio_venta, cupo_mensual_litros, decreto_referencia)
VALUES (3, 3, DATE '2026-01-01', 'GENERAL', 7.80, 4.79, NULL, 'DS-0001/2026');

-- Inventario inicial de las estaciones
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (1, 1, SYSTIMESTAMP - 10, 20000, 'GUIA-0001', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (1, 2, SYSTIMESTAMP - 10, 25000, 'GUIA-0002', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (2, 1, SYSTIMESTAMP - 10, 15000, 'GUIA-0003', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (2, 2, SYSTIMESTAMP - 10, 18000, 'GUIA-0004', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (3, 1, SYSTIMESTAMP - 10, 30000, 'GUIA-0005', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (3, 2, SYSTIMESTAMP - 10, 35000, 'GUIA-0006', NULL, 'SALDO_INICIAL');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (3, 2, SYSTIMESTAMP - 2, 5000, 'GUIA-0007', '3000-CIS', 'RECEPCION');

-- Ajustar los contadores IDENTITY despues de usar IDs explicitos
ALTER TABLE municipio              MODIFY id_municipio     GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE combustible            MODIFY id_combustible   GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE tipo_vehiculo          MODIFY id_tipo_vehiculo GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE tipo_alerta            MODIFY id_tipo_alerta   GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE regla_deteccion        MODIFY id_regla         GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE persona                MODIFY id_persona       GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE vehiculo               MODIFY id_vehiculo      GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE propiedad_vehiculo     MODIFY id_propiedad     GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE estacion               MODIFY id_estacion      GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE surtidor               MODIFY id_surtidor      GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
ALTER TABLE subvencion_combustible MODIFY id_subvencion    GENERATED BY DEFAULT AS IDENTITY (START WITH LIMIT VALUE);
COMMIT;
EXEC DBMS_UTILITY.COMPILE_SCHEMA(USER, FALSE);

-- Personal: cada funcionario es una cuenta de Oracle con UNO de los 5 roles
BEGIN
    pkg_admin.crear_personal('ADMIN_BD',       '&&DEMO_PWD', 5,  'DBA',        NULL, 'ANH', 'Administradora de base de datos');
    pkg_admin.crear_personal('AUDITOR1',       '&&DEMO_PWD', 13, 'AUDITORIA',  NULL, 'Contraloria', 'Auditor externo');
    pkg_admin.crear_personal('SUP_SOPOCACHI',  '&&DEMO_PWD', 4,  'SUPERVISOR', 1, 'ANH', 'Supervisora Estacion Sopocachi');
    pkg_admin.crear_personal('SUP_CEJA',       '&&DEMO_PWD', 8,  'SUPERVISOR', 2, 'ANH', 'Supervisor Estacion Ceja');
    pkg_admin.crear_personal('SUP_EQUIPETROL', '&&DEMO_PWD', 9,  'SUPERVISOR', 3, 'ANH', 'Supervisora Estacion Equipetrol');
    pkg_admin.crear_personal('EST_SOPOCACHI',  '&&DEMO_PWD', 14, 'ESTACION',   1, 'Combustibles Andinos SRL', 'Encargada de estacion');
    pkg_admin.crear_personal('EST_CEJA',       '&&DEMO_PWD', 15, 'ESTACION',   2, 'Servicios El Alto SA', 'Encargado de estacion');
    pkg_admin.crear_personal('EST_EQUIPETROL', '&&DEMO_PWD', 16, 'ESTACION',   3, 'Oriente Energia SRL', 'Encargada de estacion');
    pkg_admin.crear_personal('EMP_SOPOCACHI',  '&&DEMO_PWD', 10, 'EMPLEADO',   1, 'Combustibles Andinos SRL', 'Playero');
    pkg_admin.crear_personal('EMP_CEJA',       '&&DEMO_PWD', 11, 'EMPLEADO',   2, 'Servicios El Alto SA', 'Playera');
    pkg_admin.crear_personal('EMP_EQUIPETROL', '&&DEMO_PWD', 12, 'EMPLEADO',   3, 'Oriente Energia SRL', 'Playero');
    -- Clave del portal del usuario para los conductores y duenios
    FOR p IN (SELECT id_persona FROM persona WHERE id_persona <= 7) LOOP
        pkg_registro.fijar_clave_portal(p.id_persona, '&&PORTAL_DEMO_PWD');
    END LOOP;
    COMMIT;
END;
/

-- Cargas de prueba: todas verificadas con HUELLA. Funcionarios: 9 = EMP_SOPOCACHI, 10 = EMP_CEJA, 11 = EMP_EQUIPETROL.
-- Surtidores: 1/2 Sopocachi (gasolina/diesel), 3/4 Ceja, 5/6 Equipetrol.
-- E-01: cargas normales, sin alertas
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (1, 1, 1, 9, SYSTIMESTAMP - 5, 35, 'HUELLA', 'F-000001', 1);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (5, 4, 2, 9, SYSTIMESTAMP - INTERVAL '30' HOUR, 40, 'HUELLA', 'F-000002', 4);
INSERT INTO carga (id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella, tipo_despacho, cantidad_bidones) VALUES (7, 1, 9, SYSTIMESTAMP - INTERVAL '26' HOUR, 20, 'HUELLA', 'F-000003', 7, 'BIDON', 1);
-- RD-03 frecuencia: 2345-ABC carga 4 veces en 24 h -> la 4ta carga queda BLOQUEADA y el vehiculo BLOQUEADO
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (1, 1, 1, 9,  SYSTIMESTAMP - INTERVAL '20' HOUR, 10, 'HUELLA', 'F-000004', 1);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (1, 1, 3, 10, SYSTIMESTAMP - INTERVAL '15' HOUR, 10, 'HUELLA', 'F-000005', 1);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (1, 1, 1, 9,  SYSTIMESTAMP - INTERVAL '10' HOUR, 10, 'HUELLA', 'F-000006', 1);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (1, 1, 3, 10, SYSTIMESTAMP - INTERVAL '5' HOUR, 10, 'HUELLA', 'F-000007', 1);
-- RD-01 + RD-05: 4567-DEF carga en La Paz y 3 horas despues en Santa Cruz (110 L) -> BLOQUEADA
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (2, 2, 2, 9,  SYSTIMESTAMP - INTERVAL '4' HOUR, 60, 'HUELLA', 'F-000008', 2);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (2, 2, 6, 11, SYSTIMESTAMP - INTERVAL '1' HOUR, 50, 'HUELLA', 'F-000009', 2);
-- RD-06: 1122-GHI pide 55 L con un tanque de 45 L -> BLOQUEADA
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (3, 3, 5, 11, SYSTIMESTAMP - INTERVAL '2' HOUR, 55, 'HUELLA', 'F-000010', 3);
-- RD-01: 3456-JKL (segundo auto de Juan) suma 90 L en 3 horas -> BLOQUEADA
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (4, 1, 1, 9, SYSTIMESTAMP - INTERVAL '6' HOUR, 45, 'HUELLA', 'F-000011', 1);
INSERT INTO carga (id_vehiculo, id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella) VALUES (4, 1, 1, 9, SYSTIMESTAMP - INTERVAL '3' HOUR, 45, 'HUELLA', 'F-000012', 1);
-- RD-07 bidones: Pedro saca 40 L y luego 30 L en bidones -> la 2da queda BLOQUEADA y Pedro BLOQUEADO
INSERT INTO carga (id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella, tipo_despacho, cantidad_bidones) VALUES (6, 3, 10, SYSTIMESTAMP - INTERVAL '8' HOUR, 40, 'HUELLA', 'F-000013', 6, 'BIDON', 2);
INSERT INTO carga (id_persona, id_surtidor, id_funcionario, fecha_hora, cantidad_litros, metodo_verificacion, nro_factura, id_huella, tipo_despacho, cantidad_bidones) VALUES (6, 3, 10, SYSTIMESTAMP - INTERVAL '2' HOUR, 30, 'HUELLA', 'F-000014', 6, 'BIDON', 2);
-- Conteos fisicos (RF-24): Sopocachi gasolina con faltante, Ceja gasolina cuadra
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (1, 1, SYSTIMESTAMP - INTERVAL '30' MINUTE, 19500, 'CONTEO-0001', NULL, 'CONTEO_FISICO');
INSERT INTO recepcion_combustible (id_estacion, id_combustible, fecha_hora, cantidad_litros, nro_guia, placa_cisterna, tipo_registro) VALUES (2, 1, SYSTIMESTAMP - INTERVAL '30' MINUTE, 14920, 'CONTEO-0002', NULL, 'CONTEO_FISICO');
COMMIT;

-- Solicitudes de desbloqueo enviadas desde el portal (quedan PENDIENTES para el supervisor)
BEGIN
    FOR a IN (SELECT a.id_alerta, c.id_persona FROM alerta a JOIN carga c ON c.id_carga = a.id_carga
               WHERE c.nro_factura IN ('F-000009', 'F-000014')
                 AND a.id_alerta = (SELECT MIN(x.id_alerta) FROM alerta x WHERE x.id_carga = c.id_carga)) LOOP
        pkg_portal.solicitar_desbloqueo(a.id_persona, a.id_alerta,
            'Fue un viaje de trabajo documentado, adjunto la factura y pido revisar el bloqueo.');
    END LOOP;
    COMMIT;
END;
/

-- Resultado esperado: alertas, cargas BLOQUEADAS y bloqueos
COLUMN codigo_regla FORMAT A11
COLUMN placa FORMAT A10
COLUMN regla FORMAT A32
SELECT codigo_regla, placa, regla, valor_detectado, valor_umbral FROM vw_alertas_detalle ORDER BY id_alerta;
SELECT estado, COUNT(*) AS cargas FROM carga GROUP BY estado;
COLUMN bloqueado FORMAT A25
COLUMN motivo_bloqueo FORMAT A60
SELECT 'VEHICULO ' || placa AS bloqueado, motivo_bloqueo FROM vehiculo WHERE estado = 'BLOQUEADO'
UNION ALL
SELECT 'PERSONA ' || ci, motivo_bloqueo FROM persona WHERE estado = 'BLOQUEADO';
