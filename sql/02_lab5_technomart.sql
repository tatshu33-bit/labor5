-- Лабораторна 5 для Supabase PostgreSQL. Запускати після базової схеми «ТехноМарт».
-- Не містить DROP TABLE і не змінює наявні дані.

-- Індекси для трьох workload-запитів із sql/01_performance_before.sql.
CREATE INDEX IF NOT EXISTS idx_orders_delivered_date_customer
    ON orders (order_date DESC, customer_id)
    WHERE order_status = 'delivered';
CREATE INDEX IF NOT EXISTS idx_products_active_category_price
    ON products (category_id, unit_price)
    WHERE discontinued = false;
CREATE INDEX IF NOT EXISTS idx_order_items_product_order
    ON order_items (product_id, order_id);

-- Частковий індекс для черги активних замовлень.
CREATE INDEX IF NOT EXISTS idx_orders_open_date
    ON orders (order_date, customer_id)
    WHERE order_status IN ('pending', 'processing', 'shipped');

-- Представлення з коректним підрахунком замовлень/суми (агрегація рядків окремо).
CREATE OR REPLACE VIEW lab5_customer_sales_summary AS
WITH order_totals AS (
    SELECT o.order_id, o.customer_id, o.order_date,
           SUM(oi.unit_price * oi.quantity * (1 - oi.discount)) AS order_total
    FROM orders AS o
    LEFT JOIN order_items AS oi ON oi.order_id = o.order_id
    GROUP BY o.order_id, o.customer_id, o.order_date
)
SELECT c.customer_id, c.contact_name, c.customer_type, c.city,
       r.region_name,
       COUNT(ot.order_id) AS total_orders,
       COALESCE(SUM(ot.order_total), 0)::numeric(14,2) AS total_amount,
       MAX(ot.order_date) AS last_order_date
FROM customers AS c
LEFT JOIN regions AS r ON r.region_id = c.region_id
LEFT JOIN order_totals AS ot ON ot.customer_id = c.customer_id
GROUP BY c.customer_id, c.contact_name, c.customer_type, c.city, r.region_name;

CREATE OR REPLACE VIEW lab5_inventory_reorder AS
SELECT p.product_id, p.product_name, c.category_name,
       p.units_in_stock, p.units_on_order, p.reorder_level,
       s.company_name AS supplier_name
FROM products AS p
LEFT JOIN categories AS c ON c.category_id = p.category_id
LEFT JOIN suppliers AS s ON s.supplier_id = p.supplier_id
WHERE p.discontinued = false
  AND p.units_in_stock <= p.reorder_level;

-- RULE: редагований контактний view делегує зміну email клієнту.
CREATE OR REPLACE VIEW lab5_customer_contacts AS
SELECT customer_id, contact_name, email, phone, customer_type
FROM customers;

CREATE OR REPLACE RULE lab5_customer_contacts_update AS
ON UPDATE TO lab5_customer_contacts DO INSTEAD
    UPDATE customers
       SET contact_name = NEW.contact_name,
           email = NEW.email,
           phone = NEW.phone,
           customer_type = NEW.customer_type
     WHERE customer_id = OLD.customer_id;

-- Журнал усіх змін трьох основних таблиць продажів.
CREATE TABLE IF NOT EXISTS audit_log (
    log_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    table_name TEXT NOT NULL,
    operation TEXT NOT NULL CHECK (operation IN ('INSERT', 'UPDATE', 'DELETE')),
    record_id BIGINT,
    old_values JSONB,
    new_values JSONB,
    changed_by TEXT NOT NULL DEFAULT session_user,
    changed_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

-- Універсальна для таблиць із цілочисельним PK функція; ім'я PK — TG_ARGV[0].
-- SECURITY DEFINER дає змогу журналювати DML, не надаючи користувачеві доступу до audit_log.
CREATE OR REPLACE FUNCTION lab5_write_audit_log()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    row_data JSONB;
    record_key BIGINT;
BEGIN
    IF TG_OP = 'DELETE' THEN
        row_data := to_jsonb(OLD);
    ELSE
        row_data := to_jsonb(NEW);
    END IF;
    record_key := (row_data ->> TG_ARGV[0])::BIGINT;

    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.audit_log(table_name, operation, record_id, new_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, record_key, to_jsonb(NEW), session_user);
        RETURN NEW;
    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO public.audit_log(table_name, operation, record_id, old_values, new_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, record_key, to_jsonb(OLD), to_jsonb(NEW), session_user);
        RETURN NEW;
    ELSE
        INSERT INTO public.audit_log(table_name, operation, record_id, old_values, changed_by)
        VALUES (TG_TABLE_NAME, TG_OP, record_key, to_jsonb(OLD), session_user);
        RETURN OLD;
    END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_lab5_customers_audit ON customers;
CREATE TRIGGER trg_lab5_customers_audit
AFTER INSERT OR UPDATE OR DELETE ON customers
FOR EACH ROW EXECUTE FUNCTION lab5_write_audit_log('customer_id');

DROP TRIGGER IF EXISTS trg_lab5_orders_audit ON orders;
CREATE TRIGGER trg_lab5_orders_audit
AFTER INSERT OR UPDATE OR DELETE ON orders
FOR EACH ROW EXECUTE FUNCTION lab5_write_audit_log('order_id');

DROP TRIGGER IF EXISTS trg_lab5_order_items_audit ON order_items;
CREATE TRIGGER trg_lab5_order_items_audit
AFTER INSERT OR UPDATE OR DELETE ON order_items
FOR EACH ROW EXECUTE FUNCTION lab5_write_audit_log('order_item_id');

-- Валідація деталей: CHECK-и базового SQL перевіряють ціну/кількість/знижку;
-- тригер додатково перевіряє наявність батьківського запису та ненульові ключі.
CREATE OR REPLACE FUNCTION lab5_validate_order_item()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.order_id IS NULL OR NEW.product_id IS NULL THEN
        RAISE EXCEPTION 'Позиція замовлення має містити order_id та product_id';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM orders WHERE order_id = NEW.order_id) THEN
        RAISE EXCEPTION 'Замовлення % не існує', NEW.order_id;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM products WHERE product_id = NEW.product_id) THEN
        RAISE EXCEPTION 'Товар % не існує', NEW.product_id;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_lab5_validate_order_item ON order_items;
CREATE TRIGGER trg_lab5_validate_order_item
BEFORE INSERT OR UPDATE ON order_items
FOR EACH ROW EXECUTE FUNCTION lab5_validate_order_item();

-- Каскадна бізнес-логіка: зміна деталей замовлення оновлює залишки товарів.
-- Якщо товару не вистачає, операція повністю відхиляється.
CREATE OR REPLACE FUNCTION lab5_adjust_stock()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    affected_rows INTEGER;
BEGIN
    IF TG_OP = 'INSERT' THEN
        UPDATE products
           SET units_in_stock = units_in_stock - NEW.quantity
         WHERE product_id = NEW.product_id
           AND units_in_stock >= NEW.quantity;
        GET DIAGNOSTICS affected_rows = ROW_COUNT;
        IF affected_rows = 0 THEN
            RAISE EXCEPTION 'Недостатньо залишку товару %, потрібно %', NEW.product_id, NEW.quantity;
        END IF;
        RETURN NEW;
    ELSIF TG_OP = 'DELETE' THEN
        UPDATE products SET units_in_stock = units_in_stock + OLD.quantity
         WHERE product_id = OLD.product_id;
        RETURN OLD;
    ELSE
        IF OLD.product_id = NEW.product_id THEN
            UPDATE products
               SET units_in_stock = units_in_stock + OLD.quantity - NEW.quantity
             WHERE product_id = NEW.product_id
               AND units_in_stock + OLD.quantity >= NEW.quantity;
            GET DIAGNOSTICS affected_rows = ROW_COUNT;
            IF affected_rows = 0 THEN
                RAISE EXCEPTION 'Недостатньо залишку товару %, потрібно %', NEW.product_id, NEW.quantity;
            END IF;
        ELSE
            UPDATE products SET units_in_stock = units_in_stock + OLD.quantity
             WHERE product_id = OLD.product_id;
            UPDATE products
               SET units_in_stock = units_in_stock - NEW.quantity
             WHERE product_id = NEW.product_id
               AND units_in_stock >= NEW.quantity;
            GET DIAGNOSTICS affected_rows = ROW_COUNT;
            IF affected_rows = 0 THEN
                RAISE EXCEPTION 'Недостатньо залишку товару %, потрібно %', NEW.product_id, NEW.quantity;
            END IF;
        END IF;
        RETURN NEW;
    END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_lab5_adjust_stock ON order_items;
CREATE TRIGGER trg_lab5_adjust_stock
AFTER INSERT OR UPDATE OR DELETE ON order_items
FOR EACH ROW EXECUTE FUNCTION lab5_adjust_stock();

-- Матеріалізоване подання агрегованих продажів лише доставлених замовлень.
DROP MATERIALIZED VIEW IF EXISTS lab5_daily_sales_summary;
CREATE MATERIALIZED VIEW lab5_daily_sales_summary AS
SELECT o.order_date AS sale_date,
       COUNT(DISTINCT o.order_id) AS order_count,
       COALESCE(SUM(oi.unit_price * oi.quantity * (1 - oi.discount)), 0)::numeric(16,2) AS revenue,
       COALESCE(SUM(oi.quantity), 0)::bigint AS items_sold
FROM orders AS o
LEFT JOIN order_items AS oi ON oi.order_id = o.order_id
WHERE o.order_status = 'delivered'
GROUP BY o.order_date;

CREATE UNIQUE INDEX idx_lab5_daily_sales_date
    ON lab5_daily_sales_summary(sale_date);

CREATE OR REPLACE FUNCTION lab5_refresh_daily_sales()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    REFRESH MATERIALIZED VIEW lab5_daily_sales_summary;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_lab5_refresh_sales_orders ON orders;
CREATE TRIGGER trg_lab5_refresh_sales_orders
AFTER INSERT OR UPDATE OR DELETE ON orders
FOR EACH STATEMENT EXECUTE FUNCTION lab5_refresh_daily_sales();

DROP TRIGGER IF EXISTS trg_lab5_refresh_sales_items ON order_items;
CREATE TRIGGER trg_lab5_refresh_sales_items
AFTER INSERT OR UPDATE OR DELETE ON order_items
FOR EACH STATEMENT EXECUTE FUNCTION lab5_refresh_daily_sales();

-- Права Supabase: стандартна роль authenticated може читати звітні подання;
-- audit_log не відкривається клієнтським ролям.
GRANT SELECT ON lab5_customer_sales_summary, lab5_inventory_reorder,
                lab5_customer_contacts, lab5_daily_sales_summary TO authenticated;

-- Перевірки вручну:
-- SELECT * FROM lab5_customer_sales_summary ORDER BY total_amount DESC LIMIT 10;
-- SELECT * FROM lab5_inventory_reorder;
-- SELECT operation, table_name, record_id, changed_by, changed_at FROM audit_log ORDER BY log_id DESC LIMIT 10;
-- SELECT * FROM lab5_daily_sales_summary ORDER BY sale_date;
-- Для перевірки тригерів використовуйте транзакцію BEGIN; ...; SELECT ...; ROLLBACK;
