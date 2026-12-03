-- Лабораторна 5: три SELECT-запити для збереження планів ДО індексації.
-- Виконати після базового SQL ТехноМарту і перед sql/02_lab5_technomart.sql.

EXPLAIN (ANALYZE, BUFFERS)
SELECT o.order_id, o.order_date, o.order_status, c.customer_id, c.contact_name
FROM orders AS o
JOIN customers AS c ON c.customer_id = o.customer_id
WHERE o.order_status = 'delivered'
  AND o.order_date >= DATE '2024-01-01'
ORDER BY o.order_date DESC;

EXPLAIN (ANALYZE, BUFFERS)
SELECT p.product_id, p.product_name, p.unit_price, c.category_name
FROM products AS p
JOIN categories AS c ON c.category_id = p.category_id
WHERE p.discontinued = false
  AND p.category_id = 8
  AND p.unit_price BETWEEN 500 AND 10000
ORDER BY p.unit_price;

EXPLAIN (ANALYZE, BUFFERS)
SELECT p.product_id, p.product_name,
       SUM(oi.quantity) AS units_sold,
       SUM(oi.unit_price * oi.quantity * (1 - oi.discount)) AS revenue
FROM order_items AS oi
JOIN orders AS o ON o.order_id = oi.order_id
JOIN products AS p ON p.product_id = oi.product_id
WHERE o.order_status = 'delivered'
  AND oi.product_id = 17
GROUP BY p.product_id, p.product_name;
