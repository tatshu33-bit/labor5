-- НЕОБОВ'ЯЗКОВО: запускати лише з ролі з правом CREATEROLE (наприклад, адміністратор).
-- У Supabase використовуються готові ролі anon/authenticated; не створюйте LOGIN
-- користувачів для клієнтів застосунку. Для реальної системи додайте RLS-політики.

CREATE ROLE lab5_readonly NOLOGIN;
CREATE ROLE lab5_moderator NOLOGIN;
CREATE ROLE lab5_admin NOLOGIN;
GRANT lab5_readonly TO lab5_moderator;
GRANT lab5_moderator TO lab5_admin;

GRANT USAGE ON SCHEMA public TO lab5_readonly;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO lab5_readonly;
GRANT INSERT, UPDATE, DELETE ON customers, orders, order_items TO lab5_moderator;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO lab5_moderator;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO lab5_admin;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO lab5_admin;

-- Приклад LOGIN-ролі лише для локального PostgreSQL, пароль задавайте окремо й безпечно:
-- CREATE ROLE report_viewer LOGIN;
-- \password report_viewer
-- GRANT lab5_readonly TO report_viewer;
