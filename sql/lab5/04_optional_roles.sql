-- Додатковий приклад ієрархії ролей для PostgreSQL із правом CREATEROLE.
-- У Supabase запускайте лише якщо рольовий доступ дозволено адміністратором.
-- Додаток Supabase має використовувати RLS та штатні ролі authenticated/anon.

DO $$ BEGIN CREATE ROLE lab5_viewer NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE lab5_moderator NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE ROLE lab5_admin NOLOGIN; EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT lab5_viewer TO lab5_moderator;
GRANT lab5_moderator TO lab5_admin;

GRANT USAGE ON SCHEMA public TO lab5_viewer;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO lab5_viewer;
GRANT INSERT, UPDATE, DELETE ON products, customers, orders, order_items TO lab5_moderator;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO lab5_moderator;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO lab5_admin;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO lab5_admin;

-- Необов'язковий локальний тестовий логін створюється адміністратором окремо:
-- CREATE ROLE report_viewer LOGIN;
-- \password report_viewer
-- GRANT lab5_viewer TO report_viewer;
