-- ЛР №5: розширення існуючої БД ТехноМарт з ЛР №4.
-- Не видаляє базові таблиці та дані. Запускати власником БД.

-- Три індекси для основних запитів; часткові умови відповідають WHERE у запитах.
CREATE INDEX IF NOT EXISTS idx_lab5_orders_customer_date
    ON orders (customer_id, order_date DESC);
CREATE INDEX IF NOT EXISTS idx_lab5_products_category_price
    ON products (category_id, unit_price)
    WHERE discontinued = false;
CREATE INDEX IF NOT EXISTS idx_lab5_order_items_product_order
    ON order_items (product_id, order_id);

-- Частковий індекс для черги відкритих замовлень.
CREATE INDEX IF NOT EXISTS idx_lab5_orders_open_date
    ON orders (order_date DESC, customer_id)
    WHERE order_status IN ('pending', 'processing');

-- Два додаткові подання для повсякденних запитів.
CREATE OR REPLACE VIEW v_lab5_customer_revenue AS
WITH per_order AS (
    SELECT o.order_id, o.customer_id, o.order_date, o.order_status,
           coalesce(sum(oi.quantity * oi.unit_price * (1 - oi.discount)), 0)::numeric(14,2) AS order_total
    FROM orders o
    LEFT JOIN order_items oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.customer_id, o.order_date, o.order_status
)
SELECT c.customer_id, c.contact_name, c.company_name, c.customer_type,
       count(po.order_id) FILTER (WHERE po.order_status <> 'cancelled') AS orders_count,
       coalesce(sum(po.order_total) FILTER (WHERE po.order_status <> 'cancelled'), 0)::numeric(14,2) AS total_revenue,
       max(po.order_date) FILTER (WHERE po.order_status <> 'cancelled') AS last_order_date
FROM customers c
LEFT JOIN per_order po ON po.customer_id = c.customer_id
GROUP BY c.customer_id, c.contact_name, c.company_name, c.customer_type;

CREATE OR REPLACE VIEW v_lab5_reorder_list AS
SELECT p.product_id, p.product_name, c.category_name,
       p.units_in_stock, p.units_on_order, p.reorder_level,
       s.company_name AS supplier_name, s.phone AS supplier_phone
FROM products p
LEFT JOIN categories c ON c.category_id = p.category_id
LEFT JOIN suppliers s ON s.supplier_id = p.supplier_id
WHERE NOT p.discontinued AND p.units_in_stock <= p.reorder_level;

-- Рівень 2: повний audit_log, сумісний із полями, які використовує ЛР №4, 05_level3.
-- Окремий журнал для лабораторної; ЛР №4 activity_log не змінюється.
CREATE TABLE IF NOT EXISTS audit_log (
    audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    operation VARCHAR(10) NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    table_name VARCHAR(50) NOT NULL,
    record_id TEXT,
    changed_by VARCHAR(100) NOT NULL DEFAULT current_user,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    old_values JSONB,
    new_values JSONB,
    changed_columns TEXT[]
);

CREATE OR REPLACE FUNCTION fn_lab5_audit_row()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_pk TEXT := TG_ARGV[0];
    v_old JSONB;
    v_new JSONB;
    v_row JSONB;
    v_changed TEXT[];
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN v_old := to_jsonb(OLD); END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN v_new := to_jsonb(NEW); END IF;
    v_row := coalesce(v_new, v_old);

    IF TG_OP = 'UPDATE' THEN
        SELECT array_agg(n.key ORDER BY n.key)
          INTO v_changed
          FROM jsonb_each(v_new) n
          JOIN jsonb_each(v_old) o USING (key)
         WHERE n.value IS DISTINCT FROM o.value;
        IF v_changed IS NULL THEN RETURN NEW; END IF;
    END IF;

    INSERT INTO public.audit_log(operation, table_name, record_id, changed_by,
                                 old_values, new_values, changed_columns)
    VALUES (TG_OP, TG_TABLE_NAME, v_row ->> v_pk, session_user,
            v_old, v_new, v_changed);
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$;

-- ЛР №4 already audits products/customers/orders/order_items in activity_log.
-- Add audit_log triggers for the remaining business tables to avoid duplicate rows.
DROP TRIGGER IF EXISTS trg_lab5_audit_suppliers ON suppliers;
CREATE TRIGGER trg_lab5_audit_suppliers AFTER INSERT OR UPDATE OR DELETE ON suppliers
FOR EACH ROW EXECUTE FUNCTION fn_lab5_audit_row('supplier_id');
DROP TRIGGER IF EXISTS trg_lab5_audit_categories ON categories;
CREATE TRIGGER trg_lab5_audit_categories AFTER INSERT OR UPDATE OR DELETE ON categories
FOR EACH ROW EXECUTE FUNCTION fn_lab5_audit_row('category_id');
DROP TRIGGER IF EXISTS trg_lab5_audit_employees ON employees;
CREATE TRIGGER trg_lab5_audit_employees AFTER INSERT OR UPDATE OR DELETE ON employees
FOR EACH ROW EXECUTE FUNCTION fn_lab5_audit_row('employee_id');
DROP TRIGGER IF EXISTS trg_lab5_audit_regions ON regions;
CREATE TRIGGER trg_lab5_audit_regions AFTER INSERT OR UPDATE OR DELETE ON regions
FOR EACH ROW EXECUTE FUNCTION fn_lab5_audit_row('region_id');

-- Валідація контактних даних клієнта. Обмеження на customer_type уже є в DDL ЛР №4.
CREATE OR REPLACE FUNCTION fn_lab5_validate_customer_contact()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.email IS NOT NULL AND NEW.email !~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$' THEN
        RAISE EXCEPTION 'Некоректний формат email: %', NEW.email USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.phone IS NOT NULL AND NEW.phone !~ '^\+?[0-9 ()-]{7,20}$' THEN
        RAISE EXCEPTION 'Некоректний формат телефону: %', NEW.phone USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_lab5_validate_customer_contact ON customers;
CREATE TRIGGER trg_lab5_validate_customer_contact
BEFORE INSERT OR UPDATE OF email, phone ON customers
FOR EACH ROW EXECUTE FUNCTION fn_lab5_validate_customer_contact();

-- Рівень 3: денний агрегат. Ім'я відмінне від mv_daily_sales з ЛР №4,
-- тому його можна застосувати поруч із попереднь��ю роботою.
DROP MATERIALIZED VIEW IF EXISTS mv_lab5_daily_sales;
CREATE MATERIALIZED VIEW mv_lab5_daily_sales AS
SELECT o.order_date AS sale_date,
       count(DISTINCT o.order_id) AS orders_count,
       coalesce(sum(oi.quantity), 0)::bigint AS items_sold,
       coalesce(round(sum(oi.quantity * oi.unit_price * (1 - oi.discount)), 2), 0)::numeric(16,2) AS revenue
FROM orders o
LEFT JOIN order_items oi ON oi.order_id = o.order_id
WHERE o.order_status <> 'cancelled'
GROUP BY o.order_date;
CREATE UNIQUE INDEX ux_mv_lab5_daily_sales_date ON mv_lab5_daily_sales(sale_date);

CREATE OR REPLACE FUNCTION fn_lab5_refresh_daily_sales()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
    -- REFRESH MATERIALIZED VIEW CONCURRENTLY заборонений у контексті тригера/транзакції.
    REFRESH MATERIALIZED VIEW mv_lab5_daily_sales;
    RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_lab5_refresh_sales_items ON order_items;
CREATE TRIGGER trg_lab5_refresh_sales_items
AFTER INSERT OR UPDATE OR DELETE ON order_items
FOR EACH STATEMENT EXECUTE FUNCTION fn_lab5_refresh_daily_sales();
DROP TRIGGER IF EXISTS trg_lab5_refresh_sales_orders ON orders;
CREATE TRIGGER trg_lab5_refresh_sales_orders
AFTER INSERT OR DELETE OR UPDATE OF order_status, order_date ON orders
FOR EACH STATEMENT EXECUTE FUNCTION fn_lab5_refresh_daily_sales();

ANALYZE orders;
ANALYZE order_items;
ANALYZE products;

-- Перевірки вручну:
-- SELECT * FROM v_lab5_customer_revenue ORDER BY total_revenue DESC LIMIT 10;
-- SELECT * FROM v_lab5_reorder_list;
-- SELECT * FROM audit_log ORDER BY audit_id DESC LIMIT 10;
-- SELECT * FROM mv_lab5_daily_sales ORDER BY sale_date;
