-- Detiene la instalacion si algun objeto PL/SQL o vista quedo invalido
-- (SQL*Plus solo avisa "created with compilation errors"; esto lo convierte en error).
CONNECT TRAZIA_OWNER/"&&OWNER_PWD"@&&DB_CONN
EXEC DBMS_UTILITY.COMPILE_SCHEMA(USER, FALSE);
COLUMN object_name FORMAT A35
COLUMN text FORMAT A100
SELECT name AS object_name, type, line, text FROM user_errors ORDER BY name, sequence;
DECLARE
    v_lista VARCHAR2(4000);
BEGIN
    SELECT LISTAGG(object_type || ' ' || object_name, ', ') WITHIN GROUP (ORDER BY object_name)
      INTO v_lista FROM user_objects WHERE status <> 'VALID';
    IF v_lista IS NOT NULL THEN
        RAISE_APPLICATION_ERROR(-20990, 'Objetos invalidos: ' || SUBSTR(v_lista, 1, 3000));
    END IF;
    DBMS_OUTPUT.PUT_LINE('Todos los objetos del esquema estan VALIDOS.');
END;
/
