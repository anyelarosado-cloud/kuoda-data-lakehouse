----------------------------
-- CONSULTAS INDIVIDUALES
----------------------------

select * from clientes;
select * from pagos_facturacion;
select * from operaciones_viaje;
select * from lugar_turistico;
select * from proveedores;

----------------------------
-- CONSULTAS 
----------------------------
-- Segmentación y Análisis de Comportamiento de Clientes
SELECT 
    c.tipo_viajero,
    COUNT(pf.reserva_id) as total_reservas,
    SUM(pf.monto_total) as ingresos_totales,
    AVG(pf.monto_total) as ingreso_promedio,
    MAX(pf.monto_total) as compra_maxima
FROM 
    clientes c
JOIN 
    pagos_facturacion pf ON c.cliente_id = pf.cliente_id
GROUP BY 
    c.tipo_viajero
ORDER BY 
    ingresos_totales DESC;

-- Análisis de Comportamiento de Compra
SELECT 
    c.tipo_viajero,
    c.pais_residencia,
    ov.destinos,
    COUNT(*) as numero_viajes,
    AVG(pf.monto_total) as gasto_promedio,
    STDDEV(pf.monto_total) as variabilidad_gasto
FROM 
    clientes c
JOIN 
    pagos_facturacion pf ON c.cliente_id = pf.cliente_id
JOIN 
    operaciones_viaje ov ON pf.reserva_id = ov.reserva_id
GROUP BY 
    c.tipo_viajero, 
    c.pais_residencia, 
    ov.destinos
HAVING 
    COUNT(*) > 5
ORDER BY 
    gasto_promedio DESC
LIMIT 20;

-- Análisis de Lugares Turísticos más Populares
SELECT 
    lt.lugar_visitado,
    COUNT(DISTINCT ov.reserva_id) as total_reservas,
    SUM(ov.costo_total) as ingresos_totales,
    AVG(ov.duracion_dias) as duracion_promedio
FROM 
    lugar_turistico lt
JOIN 
    operaciones_viaje ov ON lt.codigo_lugar = ov.codigo_lugar
GROUP BY 
    lt.lugar_visitado
ORDER BY 
    total_reservas DESC

-- Análisis de Proveedores por Servicio y Rendimiento:
SELECT 
    p.categoria_servicio,
    COUNT(DISTINCT p.proveedor_id) as total_proveedores,
    SUM(ov.costo_servicio) as ingresos_totales_servicio,
    AVG(ov.costo_servicio) as ingreso_promedio_servicio,
    COUNT(DISTINCT ov.reserva_id) as total_reservas
FROM 
    proveedores p
JOIN 
    operaciones_viaje ov ON p.proveedor_id = ov.proveedor_id
GROUP BY 
    p.categoria_servicio
ORDER BY 
    total_reservas DESC, 
    ingresos_totales_servicio DESC;

-- Identificación de Clientes con Mayor Probabilidad de Compra
-- Modelo de Scoring basado en comportamiento histórico, interacciones y sentimiento
WITH cliente_metricas AS (
    SELECT 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.email,
        c.tipo_viajero,
        c.valor_total_compras,
        c.numero_viajes,
        c.sentimiento_predominante,
        c.ultima_interaccion,
        c.fecha_ultima_compra,
        -- Calcular días desde última compra (compatible con Athena)
        DATE_DIFF('day', CAST(c.fecha_ultima_compra AS DATE), CURRENT_DATE) AS dias_desde_ultima_compra,
        -- Métricas de comportamiento histórico
        COUNT(DISTINCT pf.reserva_id) AS total_reservas_historicas,
        AVG(pf.monto_total) AS promedio_transaccion,
        MAX(pf.monto_total) AS compra_maxima,
        COUNT(DISTINCT ov.destinos) AS destinos_visitados,
        -- Frecuencia de compra (reservas por año)
        CASE 
            WHEN MIN(CAST(pf.fecha_reserva AS DATE)) IS NOT NULL THEN
                COUNT(DISTINCT pf.reserva_id) / 
                GREATEST(1.0, 
                    DATE_DIFF('day', 
                        MIN(CAST(pf.fecha_reserva AS DATE)), 
                        CURRENT_DATE
                    ) / 365.0
                )
            ELSE 0.0
        END AS frecuencia_compras_anual
    FROM 
        clientes c
    LEFT JOIN 
        pagos_facturacion pf ON c.cliente_id = pf.cliente_id
    LEFT JOIN 
        operaciones_viaje ov ON pf.reserva_id = ov.reserva_id
    GROUP BY 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.email,
        c.tipo_viajero,
        c.valor_total_compras,
        c.numero_viajes,
        c.sentimiento_predominante,
        c.ultima_interaccion,
        c.fecha_ultima_compra
),
cliente_scoring AS (
    SELECT 
        *,
        -- SCORING: Calcular puntuación de propensión a compra (0-100)
        -- Factor 1: Valor histórico (30 puntos)
        LEAST(30, 
            CASE 
                WHEN valor_total_compras >= 40000 THEN 30
                WHEN valor_total_compras >= 30000 THEN 25
                WHEN valor_total_compras >= 20000 THEN 20
                WHEN valor_total_compras >= 10000 THEN 15
                WHEN valor_total_compras >= 5000 THEN 10
                ELSE 5
            END
        ) AS score_valor,
        
        -- Factor 2: Frecuencia de compra (25 puntos)
        LEAST(25,
            CASE 
                WHEN frecuencia_compras_anual >= 5 THEN 25
                WHEN frecuencia_compras_anual >= 3 THEN 20
                WHEN frecuencia_compras_anual >= 2 THEN 15
                WHEN frecuencia_compras_anual >= 1 THEN 10
                WHEN numero_viajes >= 3 THEN 8
                ELSE 5
            END
        ) AS score_frecuencia,
        
        -- Factor 3: Recencia (20 puntos - más reciente = mayor score)
        LEAST(20,
            CASE 
                WHEN dias_desde_ultima_compra <= 30 THEN 20
                WHEN dias_desde_ultima_compra <= 90 THEN 15
                WHEN dias_desde_ultima_compra <= 180 THEN 10
                WHEN dias_desde_ultima_compra <= 365 THEN 5
                ELSE 2
            END
        ) AS score_recencia,
        
        -- Factor 4: Tipo de viajero (10 puntos)
        CASE 
            WHEN tipo_viajero = 'Grupo' THEN 10
            WHEN tipo_viajero = 'Familia' THEN 8
            WHEN tipo_viajero = 'Pareja' THEN 6
            ELSE 4
        END AS score_tipo_viajero,
        
        -- Factor 5: Sentimiento (10 puntos)
        CASE 
            WHEN sentimiento_predominante = 'positivo' THEN 10
            WHEN sentimiento_predominante = 'neutro' THEN 7
            ELSE 3
        END AS score_sentimiento,
        
        -- Factor 6: Última interacción (5 puntos)
        CASE 
            WHEN ultima_interaccion = 'reserva' THEN 5
            WHEN ultima_interaccion = 'consulta' THEN 4
            WHEN ultima_interaccion = 'agradecimiento' THEN 3
            ELSE 2
        END AS score_interaccion
        
    FROM 
        cliente_metricas
)
SELECT 
    cliente_id,
    nombre,
    apellido,
    email,
    tipo_viajero,
    valor_total_compras,
    numero_viajes,
    total_reservas_historicas,
    promedio_transaccion,
    dias_desde_ultima_compra,
    frecuencia_compras_anual,
    sentimiento_predominante,
    ultima_interaccion,
    -- Puntuación total de propensión a compra
    (score_valor + score_frecuencia + score_recencia + 
     score_tipo_viajero + score_sentimiento + score_interaccion) AS score_propension_compra,
    -- Categorización
    CASE 
        WHEN (score_valor + score_frecuencia + score_recencia + 
              score_tipo_viajero + score_sentimiento + score_interaccion) >= 80 THEN 'Alta Probabilidad'
        WHEN (score_valor + score_frecuencia + score_recencia + 
              score_tipo_viajero + score_sentimiento + score_interaccion) >= 60 THEN 'Media-Alta Probabilidad'
        WHEN (score_valor + score_frecuencia + score_recencia + 
              score_tipo_viajero + score_sentimiento + score_interaccion) >= 40 THEN 'Media Probabilidad'
        WHEN (score_valor + score_frecuencia + score_recencia + 
              score_tipo_viajero + score_sentimiento + score_interaccion) >= 20 THEN 'Baja-Media Probabilidad'
        ELSE 'Baja Probabilidad'
    END AS categoria_probabilidad,
    -- Detalles de scoring
    score_valor,
    score_frecuencia,
    score_recencia,
    score_tipo_viajero,
    score_sentimiento,
    score_interaccion
FROM 
    cliente_scoring
WHERE 
    -- Filtrar solo clientes con historial
    total_reservas_historicas > 0
ORDER BY 
    score_propension_compra DESC,
    valor_total_compras DESC
LIMIT 100;

-- Detección de Riesgos de Abandono mediante Análisis de Sentimiento
-- Combina sentimiento, tipo de interacción y patrones de comportamiento
WITH cliente_comportamiento AS (
    SELECT 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.email,
        c.tipo_viajero,
        c.valor_total_compras,
        c.numero_viajes,
        c.sentimiento_predominante,
        c.ultima_interaccion,
        c.fecha_ultima_compra,
        -- Calcular días desde última compra
        DATE_DIFF('day', CAST(c.fecha_ultima_compra AS DATE), CURRENT_DATE) AS dias_desde_ultima_compra,
        -- Métricas de comportamiento histórico
        COUNT(DISTINCT pf.reserva_id) AS total_reservas_historicas,
        AVG(pf.monto_total) AS promedio_transaccion,
        MIN(CAST(pf.fecha_reserva AS DATE)) AS primera_reserva,
        MAX(CAST(pf.fecha_reserva AS DATE)) AS ultima_reserva,
        -- Frecuencia de compra (reservas por año)
        CASE 
            WHEN MIN(CAST(pf.fecha_reserva AS DATE)) IS NOT NULL THEN
                COUNT(DISTINCT pf.reserva_id) / 
                GREATEST(1.0, 
                    DATE_DIFF('day', 
                        MIN(CAST(pf.fecha_reserva AS DATE)), 
                        CURRENT_DATE
                    ) / 365.0
                )
            ELSE 0.0
        END AS frecuencia_compras_anual,
        -- Contar quejas (interacciones negativas)
        SUM(CASE WHEN pf.estado_pago = 'Cancelado' THEN 1 ELSE 0 END) AS reservas_canceladas,
        COUNT(DISTINCT CASE WHEN pf.estado_pago = 'Cancelado' THEN pf.reserva_id END) AS total_cancelaciones
    FROM 
        clientes c
    LEFT JOIN 
        pagos_facturacion pf ON c.cliente_id = pf.cliente_id
    GROUP BY 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.email,
        c.tipo_viajero,
        c.valor_total_compras,
        c.numero_viajes,
        c.sentimiento_predominante,
        c.ultima_interaccion,
        c.fecha_ultima_compra
),
cliente_riesgo AS (
    SELECT 
        *,
        -- SCORING DE RIESGO DE ABANDONO (0-100, mayor = más riesgo)
        
        -- Factor 1: Sentimiento (30 puntos - más importante)
        CASE 
            WHEN sentimiento_predominante = 'negativo' THEN 30
            WHEN sentimiento_predominante = 'neutro' THEN 15
            ELSE 5
        END AS score_sentimiento,
        
        -- Factor 2: Tipo de última interacción (25 puntos)
        CASE 
            WHEN ultima_interaccion = 'queja' THEN 25
            WHEN ultima_interaccion = 'consulta' AND sentimiento_predominante = 'negativo' THEN 20
            WHEN ultima_interaccion = 'consulta' THEN 10
            WHEN ultima_interaccion = 'agradecimiento' THEN 3
            WHEN ultima_interaccion = 'reserva' THEN 5
            ELSE 15
        END AS score_interaccion,
        
        -- Factor 3: Inactividad / Recencia (20 puntos)
        CASE 
            WHEN dias_desde_ultima_compra > 365 THEN 20
            WHEN dias_desde_ultima_compra > 180 THEN 15
            WHEN dias_desde_ultima_compra > 90 THEN 10
            WHEN dias_desde_ultima_compra > 60 THEN 7
            WHEN dias_desde_ultima_compra > 30 THEN 5
            ELSE 2
        END AS score_inactividad,
        
        -- Factor 4: Cancelaciones (15 puntos)
        CASE 
            WHEN total_cancelaciones >= 3 THEN 15
            WHEN total_cancelaciones = 2 THEN 12
            WHEN total_cancelaciones = 1 THEN 8
            WHEN reservas_canceladas > 0 THEN 5
            ELSE 0
        END AS score_cancelaciones,
        
        -- Factor 5: Disminución de frecuencia (10 puntos)
        CASE 
            WHEN frecuencia_compras_anual > 0 AND dias_desde_ultima_compra > 180 THEN
                CASE 
                    WHEN dias_desde_ultima_compra > (365 / frecuencia_compras_anual) * 2 THEN 10
                    WHEN dias_desde_ultima_compra > (365 / frecuencia_compras_anual) * 1.5 THEN 7
                    ELSE 3
                END
            ELSE 0
        END AS score_frecuencia_decreciente
        
    FROM 
        cliente_comportamiento
    WHERE 
        total_reservas_historicas > 0  -- Solo clientes con historial
)
SELECT 
    cliente_id,
    nombre,
    apellido,
    email,
    tipo_viajero,
    valor_total_compras,
    numero_viajes,
    total_reservas_historicas,
    frecuencia_compras_anual,
    dias_desde_ultima_compra,
    sentimiento_predominante,
    ultima_interaccion,
    total_cancelaciones,
    -- Score total de riesgo de abandono
    (score_sentimiento + score_interaccion + score_inactividad + 
     score_cancelaciones + score_frecuencia_decreciente) AS score_riesgo_abandono,
    -- Categorización del riesgo
    CASE 
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 70 THEN 'Alto Riesgo'
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 50 THEN 'Riesgo Medio-Alto'
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 30 THEN 'Riesgo Medio'
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 15 THEN 'Riesgo Bajo-Medio'
        ELSE 'Riesgo Bajo'
    END AS categoria_riesgo,
    -- Señales de alerta específicas
    CASE 
        WHEN sentimiento_predominante = 'negativo' AND ultima_interaccion = 'queja' THEN 'Alerta Crítica: Queja con sentimiento negativo'
        WHEN sentimiento_predominante = 'negativo' AND dias_desde_ultima_compra > 90 THEN 'Alerta: Sentimiento negativo + inactividad'
        WHEN ultima_interaccion = 'queja' AND total_cancelaciones > 0 THEN 'Alerta: Queja reciente + cancelaciones previas'
        WHEN dias_desde_ultima_compra > 365 THEN 'Alerta: Cliente inactivo más de 1 año'
        WHEN total_cancelaciones >= 2 THEN 'Alerta: Múltiples cancelaciones'
        ELSE 'Sin alertas críticas'
    END AS alerta_principal,
    -- Detalles de scoring
    score_sentimiento,
    score_interaccion,
    score_inactividad,
    score_cancelaciones,
    score_frecuencia_decreciente,
    -- Recomendaciones
    CASE 
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 70 THEN 
            'Acción inmediata: Contacto personalizado, oferta especial, encuesta de satisfacción'
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 50 THEN 
            'Acción recomendada: Seguimiento, ofertas personalizadas, mejora del servicio'
        WHEN (score_sentimiento + score_interaccion + score_inactividad + 
              score_cancelaciones + score_frecuencia_decreciente) >= 30 THEN 
            'Monitoreo: Seguimiento regular, comunicación proactiva'
        ELSE 
            'Monitoreo estándar'
    END AS recomendacion_accion
FROM 
    cliente_riesgo
ORDER BY 
    score_riesgo_abandono DESC,
    valor_total_compras DESC,
    dias_desde_ultima_compra DESC
LIMIT 200;

-- Versión Simplificada: Detección de Riesgos de Abandono
-- Query simplificada: máximo 60 puntos (evita scores de 100)
WITH riesgo_calc AS (
    SELECT 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.email,
        c.tipo_viajero,
        c.valor_total_compras,
        c.sentimiento_predominante,
        c.ultima_interaccion,
        DATE_DIFF('day', CAST(c.fecha_ultima_compra AS DATE), CURRENT_DATE) AS dias_inactivo,
        COUNT(DISTINCT CASE WHEN pf.estado_pago = 'Cancelado' THEN pf.reserva_id END) AS cancelaciones,
        -- Score simplificado: máximo 60 puntos
        (CASE WHEN c.sentimiento_predominante = 'negativo' THEN 25 ELSE 0 END +
         CASE WHEN c.ultima_interaccion = 'queja' THEN 20 ELSE 0 END +
         CASE WHEN DATE_DIFF('day', CAST(c.fecha_ultima_compra AS DATE), CURRENT_DATE) > 180 THEN 10 ELSE 0 END +
         CASE WHEN COUNT(DISTINCT CASE WHEN pf.estado_pago = 'Cancelado' THEN pf.reserva_id END) >= 2 THEN 5 ELSE 0 END) AS score
    FROM clientes c
    LEFT JOIN pagos_facturacion pf ON c.cliente_id = pf.cliente_id
    WHERE EXISTS (SELECT 1 FROM pagos_facturacion WHERE cliente_id = c.cliente_id)
    GROUP BY c.cliente_id, c.nombre, c.apellido, c.email, c.tipo_viajero, 
             c.valor_total_compras, c.sentimiento_predominante, c.ultima_interaccion, c.fecha_ultima_compra
)
SELECT 
    cliente_id,
    nombre,
    apellido,
    email,
    tipo_viajero,
    valor_total_compras,
    sentimiento_predominante,
    ultima_interaccion,
    dias_inactivo,
    cancelaciones,
    score AS score_riesgo,
    CASE 
        WHEN score >= 40 THEN 'Alto Riesgo'
        WHEN score >= 25 THEN 'Riesgo Medio'
        ELSE 'Riesgo Bajo'
    END AS categoria
FROM riesgo_calc
WHERE score >= 15
ORDER BY score DESC, valor_total_compras DESC
LIMIT 100;

----------------------------
-- VISTAS
----------------------------

-- Vista de Valor del Cliente

CREATE OR REPLACE VIEW vista_valor_cliente AS
WITH cliente_valor AS (
    SELECT 
        c.cliente_id,
        c.nombre,
        c.apellido,
        c.tipo_viajero,
        COUNT(DISTINCT ov.reserva_id) AS total_viajes,
        SUM(ov.costo_total) AS lifetime_value,
        AVG(ov.duracion_dias) AS promedio_duracion_viaje,
        COUNT(DISTINCT ov.destinos) AS destinos_visitados,
        MAX(ov.fecha_inicio) AS ultima_fecha_compra,
        CASE 
            WHEN SUM(ov.costo_total) > 5000 THEN 'VIP'
            WHEN SUM(ov.costo_total) > 2000 THEN 'Frecuente'
            ELSE 'Ocasional'
        END AS categoria_cliente
    FROM 
        clientes c
    INNER JOIN 
        operaciones_viaje ov ON c.cliente_id = ov.cliente_id
    GROUP BY 
        c.cliente_id, 
        c.nombre, 
        c.apellido, 
        c.tipo_viajero
    HAVING 
        COUNT(DISTINCT ov.reserva_id) > 0
)
SELECT * FROM cliente_valor


-- Vista de Análisis de Destinos
CREATE OR REPLACE VIEW vista_analisis_destinos AS
WITH destinos_stats AS (
    SELECT 
        destinos,
        COUNT(DISTINCT reserva_id) AS total_reservas,
        SUM(costo_total) AS ingresos_totales,
        AVG(costo_total) AS precio_promedio,
        AVG(duracion_dias) AS duracion_promedio,
        COUNT(DISTINCT cliente_id) AS clientes_unicos,
        COUNT(DISTINCT proveedor_id) AS proveedores_involucrados,
        APPROX_PERCENTILE(costo_total, 0.5) AS precio_mediano
    FROM 
        operaciones_viaje
    WHERE 
        destinos IS NOT NULL 
        AND destinos != ''
    GROUP BY 
        destinos
)
SELECT * FROM destinos_stats
WHERE 
    total_reservas > 0
ORDER BY 
    total_reservas DESC, 
    ingresos_totales DESC
