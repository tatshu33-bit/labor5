-- Повторити після sql/lab5/02_lab5_extension.sql та порівняти actual time/BUFFERS.

\echo 'Q1: замовлення клієнта за датою'
EXPLAIN (ANALYZE, BUFFERS)
SELECT o.order_id, o.order_date, o.order_status,
       count(oi.order_item_id) AS lines,
       coalesce(round(sum(oi.quantity * oi.unit_price * (1 - oi.discount)), 2), 0) AS total
FROM orders o
LEFT JOIN order_items oi ON oi.order_id = o.order_id
WHERE o.customer_id = 1
GROUP BY o.order_id, o.order_date, o.order_status
ORDER BY o.order_date DESC;

\echo 'Q2: складські товари категорії у ціновому діапазоні'
EXPLAIN (ANALYZE, BUFFERS)
SELECT product_id, product_name, unit_price, units_in_stock
FROM products
WHERE category_id = 8 AND discontinued = false
  AND unit_price BETWEEN 500 AND 10000
ORDER BY unit_price;

\echo 'Q3: продажі товару у доставлених замовленнях'
EXPLAIN (ANALYZE, BUFFERS)
SELECT p.product_name, count(DISTINCT o.order_id) AS orders_count,
       sum(oi.quantity) AS units_sold,
       round(sum(oi.quantity * oi.unit_price * (1 - oi.discount)), 2) AS revenue
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
JOIN products p ON p.product_id = oi.product_id
WHERE oi.product_id = 17 AND o.order_status = 'delivered'
GROUP BY p.product_name;

-- Лічильники використання індексів (статистика з часу запуску/скидання).
SELECT schemaname, relname, indexrelname, idx_scan, idx_tup_read, idx_tup_fetch
FROM pg_stat_user_indexes
WHERE schemaname = 'public'
ORDER BY relname, indexrelname;

-- Доступно, якщо розширення pg_stat_statements увімкнено адміністратором.
-- SELECT query, calls, total_exec_time, mean_exec_time, max_exec_time
-- FROM pg_stat_statements ORDER BY mean_exec_time DESC LIMIT 10;
