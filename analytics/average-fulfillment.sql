-- Cross-check for the ADX result: the same calculation run directly on Azure SQL
-- (portal: SQL database free-sql-db-5534839 > Query editor).
-- If both give the same numbers, the analytics result is correct.
-- placed_at and fulfilled_at are UTC. Only completed orders (status 2) count.

-- 1. Average, fastest and slowest time from placed to fulfilled, in minutes
SELECT
    COUNT(*) AS completed_orders,
    ROUND(AVG(DATEDIFF_BIG(MILLISECOND, placed_at, fulfilled_at) / 60000.0), 2) AS avg_minutes,
    ROUND(MIN(DATEDIFF_BIG(MILLISECOND, placed_at, fulfilled_at) / 60000.0), 2) AS min_minutes,
    ROUND(MAX(DATEDIFF_BIG(MILLISECOND, placed_at, fulfilled_at) / 60000.0), 2) AS max_minutes
FROM dbo.orders
WHERE status = 2 AND fulfilled_at IS NOT NULL;

-- 2. The same average per 15-minute period (by the time the order was placed)
SELECT
    DATEADD(MINUTE, (DATEDIFF(MINUTE, '2000-01-01', placed_at) / 15) * 15, '2000-01-01') AS period_start,
    COUNT(*) AS completed_orders,
    ROUND(AVG(DATEDIFF_BIG(MILLISECOND, placed_at, fulfilled_at) / 60000.0), 2) AS avg_minutes
FROM dbo.orders
WHERE status = 2 AND fulfilled_at IS NOT NULL
GROUP BY DATEADD(MINUTE, (DATEDIFF(MINUTE, '2000-01-01', placed_at) / 15) * 15, '2000-01-01')
ORDER BY period_start;
