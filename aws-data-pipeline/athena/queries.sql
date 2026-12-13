-- Run in the Athena workgroup created by Terraform (<project>-<env>-wg),
-- against the curated database (<project>_<env>_curated).

-- 1. Preview curated data
SELECT * FROM orders LIMIT 20;

-- 2. Daily revenue
SELECT order_date,
       COUNT(DISTINCT order_id)    AS orders,
       ROUND(SUM(total_amount), 2) AS revenue
FROM orders
GROUP BY order_date
ORDER BY order_date;

-- 3. Revenue by category (partition-pruned to one month)
SELECT category,
       SUM(quantity)               AS units,
       ROUND(SUM(total_amount), 2) AS revenue
FROM orders
WHERE year = '2026' AND month = '12'
GROUP BY category
ORDER BY revenue DESC;

-- 4. Top customers
SELECT customer_id,
       COUNT(DISTINCT order_id)    AS orders,
       ROUND(SUM(total_amount), 2) AS lifetime_value
FROM orders
GROUP BY customer_id
ORDER BY lifetime_value DESC
LIMIT 10;

-- 5. Compare raw vs curated row counts (data-quality check)
-- SELECT 'raw' AS zone, COUNT(*) FROM <project>_<env>_raw.orders
-- UNION ALL
-- SELECT 'curated', COUNT(*) FROM <project>_<env>_curated.orders;

-- 6. Inspect partitions registered by the curated crawler
SHOW PARTITIONS orders;
