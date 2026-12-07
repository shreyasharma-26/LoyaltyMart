-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 02_products_sales_logic.sql
-- Module : Products, Sales & Purchase History (Member 2 - Shreya Sharma)
-- DBMS   : MySQL 8.0+ (compliant with ONLY_FULL_GROUP_BY)
--
-- Contents
--   1. Function   : fn_calculate_line_total
--   2. Procedures : sp_add_product, sp_restock_product,
--                   sp_update_product_price, sp_record_sale,
--                   sp_get_customer_purchase_history, sp_get_sale_details
--   3. Views      : vw_product_stock_status, vw_sales_summary,
--                   vw_customer_purchase_history, vw_product_sales_summary
--
-- Design notes (for viva)
--   * Atomic multi-item sale (sp_record_sale):
--     Accepts a customer ID and a JSON array of {product_id, quantity}
--     objects so an entire multi-item receipt succeeds or rolls back as
--     one unit. Inside START TRANSACTION ... COMMIT, each product row
--     is locked with SELECT ... FOR UPDATE, checked for sufficient stock,
--     priced from Products.unit_price, inserted into Sale_Items, and
--     deducted from Products.stock_quantity. If any item fails (bad ID,
--     invalid quantity, duplicate line, or insufficient stock), the EXIT
--     HANDLER rolls back all Sale_Items, stock deductions, and the Sales
--     header.
--   * No duplicate trigger logic:
--     Stock deduction and total calculation live cleanly in
--     sp_record_sale, backed by CHECK constraints (chk_products_stock,
--     chk_sale_items_qty, chk_sale_items_line_total) at the table level.
--     No triggers are added because they would duplicate procedure logic.
--   * Integration note for Member 3 (Tushar):
--     After sp_record_sale commits and outputs p_sale_id, call
--     sp_award_sale_points(p_customer_id, p_sale_id, total_amount, @pts)
--     to credit loyalty points in Loyalty_Accounts and
--     Loyalty_Transactions. Calling sp_award_sale_points outside
--     sp_record_sale avoids MySQL's implicit commit from nested START
--     TRANSACTION statements.
--
-- Run order: AFTER 01_customers_loyalty_schema.sql and
--            02_products_sales_schema.sql.
-- =====================================================================

USE loyaltymart;

DROP VIEW      IF EXISTS vw_product_sales_summary;
DROP VIEW      IF EXISTS vw_customer_purchase_history;
DROP VIEW      IF EXISTS vw_sales_summary;
DROP VIEW      IF EXISTS vw_product_stock_status;
DROP PROCEDURE IF EXISTS sp_get_sale_details;
DROP PROCEDURE IF EXISTS sp_get_customer_purchase_history;
DROP PROCEDURE IF EXISTS sp_record_sale;
DROP PROCEDURE IF EXISTS sp_update_product_price;
DROP PROCEDURE IF EXISTS sp_restock_product;
DROP PROCEDURE IF EXISTS sp_add_product;
DROP FUNCTION  IF EXISTS fn_calculate_line_total;

DELIMITER $$

-- ---------------------------------------------------------------------
-- 1. FUNCTION: Calculate line total from unit price and quantity
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_calculate_line_total (
    p_unit_price DECIMAL(10, 2),
    p_quantity   INT UNSIGNED
)
RETURNS DECIMAL(12, 2)
DETERMINISTIC
NO SQL
BEGIN
    IF p_unit_price IS NULL OR p_unit_price < 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Unit price cannot be NULL or negative';
    END IF;
    IF p_quantity IS NULL OR p_quantity = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Quantity must be a positive integer';
    END IF;

    RETURN ROUND(p_unit_price * p_quantity, 2);
END$$

-- ---------------------------------------------------------------------
-- 2. PROCEDURE: Add a new product to the catalogue
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_add_product (
    IN  p_product_name   VARCHAR(120),
    IN  p_category       VARCHAR(60),
    IN  p_unit_price     DECIMAL(10, 2),
    IN  p_stock_quantity INT UNSIGNED,
    OUT p_product_id     INT UNSIGNED
)
BEGIN
    IF p_product_name IS NULL OR CHAR_LENGTH(TRIM(p_product_name)) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product name is required';
    END IF;
    IF p_category IS NULL OR CHAR_LENGTH(TRIM(p_category)) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product category is required';
    END IF;
    IF p_unit_price IS NULL OR p_unit_price < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unit price cannot be NULL or negative';
    END IF;
    IF p_stock_quantity IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Stock quantity is required';
    END IF;

    INSERT INTO Products (product_name, category, unit_price, stock_quantity)
    VALUES (TRIM(p_product_name), TRIM(p_category), p_unit_price, p_stock_quantity);

    SET p_product_id = LAST_INSERT_ID();
END$$

-- ---------------------------------------------------------------------
-- 3. PROCEDURE: Restock an existing product safely under row lock
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_restock_product (
    IN p_product_id   INT UNSIGNED,
    IN p_add_quantity INT UNSIGNED
)
BEGIN
    DECLARE v_current_stock INT UNSIGNED DEFAULT NULL;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_product_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product ID is required';
    END IF;
    IF p_add_quantity IS NULL OR p_add_quantity = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Restock quantity must be positive';
    END IF;

    START TRANSACTION;
        SELECT stock_quantity
          INTO v_current_stock
          FROM Products
         WHERE product_id = p_product_id
         FOR UPDATE;

        IF v_current_stock IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product not found';
        END IF;

        UPDATE Products
           SET stock_quantity = stock_quantity + p_add_quantity
         WHERE product_id = p_product_id;
    COMMIT;
END$$

-- ---------------------------------------------------------------------
-- 4. PROCEDURE: Update catalogue price without altering historical sales
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_update_product_price (
    IN p_product_id INT UNSIGNED,
    IN p_new_price  DECIMAL(10, 2)
)
BEGIN
    IF p_product_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product ID is required';
    END IF;
    IF p_new_price IS NULL OR p_new_price < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unit price cannot be NULL or negative';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM Products WHERE product_id = p_product_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product not found';
    END IF;

    UPDATE Products
       SET unit_price = p_new_price
     WHERE product_id = p_product_id;
END$$

-- ---------------------------------------------------------------------
-- 5. PROCEDURE: Record a complete single- or multi-item sale atomically
--    Input format for p_items_json:
--      '[{"product_id": 1, "quantity": 2}, {"product_id": 4, "quantity": 3}]'
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_record_sale (
    IN  p_customer_id INT UNSIGNED,
    IN  p_items_json  JSON,
    OUT p_sale_id     INT UNSIGNED
)
BEGIN
    DECLARE v_customer_exists INT UNSIGNED   DEFAULT NULL;
    DECLARE v_item_count      INT UNSIGNED   DEFAULT 0;
    DECLARE v_idx             INT UNSIGNED   DEFAULT 0;
    DECLARE v_item            JSON           DEFAULT NULL;
    DECLARE v_pid_json        JSON           DEFAULT NULL;
    DECLARE v_qty_json        JSON           DEFAULT NULL;
    DECLARE v_pid_signed      BIGINT         DEFAULT NULL;
    DECLARE v_qty_signed      BIGINT         DEFAULT NULL;
    DECLARE v_product_id      INT UNSIGNED   DEFAULT NULL;
    DECLARE v_quantity        INT UNSIGNED   DEFAULT NULL;
    DECLARE v_unit_price      DECIMAL(10, 2) DEFAULT NULL;
    DECLARE v_stock           INT UNSIGNED   DEFAULT NULL;
    DECLARE v_line_total      DECIMAL(12, 2) DEFAULT 0.00;
    DECLARE v_total_amount    DECIMAL(12, 2) DEFAULT 0.00;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SET p_sale_id = NULL;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Duplicate product in the same sale; combine quantities into one line';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_sale_id = NULL;
        RESIGNAL;
    END;

    IF p_customer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer ID is required';
    END IF;

    IF p_items_json IS NULL
       OR JSON_TYPE(p_items_json) <> 'ARRAY'
       OR JSON_LENGTH(p_items_json) = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Sale must contain a non-empty JSON array of items';
    END IF;

    SET p_sale_id = NULL;
    SET v_item_count = JSON_LENGTH(p_items_json);

    START TRANSACTION;
        SELECT customer_id
          INTO v_customer_exists
          FROM Customers
         WHERE customer_id = p_customer_id;

        IF v_customer_exists IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
        END IF;

        INSERT INTO Sales (customer_id, total_amount)
        VALUES (p_customer_id, 0.00);

        SET p_sale_id = LAST_INSERT_ID();

        WHILE v_idx < v_item_count DO
            SET v_item = JSON_EXTRACT(p_items_json, CONCAT('$[', v_idx, ']'));

            IF v_item IS NULL OR JSON_TYPE(v_item) <> 'OBJECT' THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Each sale item must be a JSON object with product_id and quantity';
            END IF;

            SET v_pid_json = JSON_EXTRACT(v_item, '$.product_id');
            SET v_qty_json = JSON_EXTRACT(v_item, '$.quantity');

            IF v_pid_json IS NULL OR JSON_TYPE(v_pid_json) <> 'INTEGER' THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Product ID must be a positive integer';
            END IF;

            IF v_qty_json IS NULL OR JSON_TYPE(v_qty_json) <> 'INTEGER' THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Quantity must be a positive integer';
            END IF;

            SET v_pid_signed = CAST(v_pid_json AS SIGNED);
            SET v_qty_signed = CAST(v_qty_json AS SIGNED);

            IF v_pid_signed <= 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Product ID must be a positive integer';
            END IF;

            IF v_qty_signed <= 0 THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Quantity must be a positive integer';
            END IF;

            SET v_product_id = CAST(v_pid_signed AS UNSIGNED);
            SET v_unit_price = NULL;
            SET v_stock      = NULL;

            -- Lock product row so concurrent sales cannot oversell stock.
            SELECT unit_price, stock_quantity
              INTO v_unit_price, v_stock
              FROM Products
             WHERE product_id = v_product_id
             FOR UPDATE;

            IF v_unit_price IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product not found';
            END IF;

            IF v_stock < v_qty_signed THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Insufficient stock for product';
            END IF;

            SET v_quantity   = CAST(v_qty_signed AS UNSIGNED);
            SET v_line_total = fn_calculate_line_total(v_unit_price, v_quantity);

            INSERT INTO Sale_Items (sale_id, product_id, quantity, unit_price, line_total)
            VALUES (p_sale_id, v_product_id, v_quantity, v_unit_price, v_line_total);

            UPDATE Products
               SET stock_quantity = stock_quantity - v_quantity
             WHERE product_id = v_product_id;

            SET v_total_amount = v_total_amount + v_line_total;
            SET v_idx = v_idx + 1;
        END WHILE;

        UPDATE Sales
           SET total_amount = v_total_amount
         WHERE sale_id = p_sale_id;
    COMMIT;
END$$

-- ---------------------------------------------------------------------
-- 6. PROCEDURE: Retrieve a customer's purchase history
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_get_customer_purchase_history (
    IN p_customer_id INT UNSIGNED
)
BEGIN
    IF p_customer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer ID is required';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM Customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;

    SELECT sale_id,
           sale_date,
           item_count,
           total_units,
           total_amount
      FROM vw_sales_summary
     WHERE customer_id = p_customer_id
     ORDER BY sale_date DESC, sale_id DESC;

    SELECT sale_id,
           sale_date,
           sale_item_id,
           product_id,
           product_name,
           category,
           quantity,
           unit_price,
           line_total
      FROM vw_customer_purchase_history
     WHERE customer_id = p_customer_id
     ORDER BY sale_date DESC, sale_id DESC, sale_item_id ASC;
END$$

-- ---------------------------------------------------------------------
-- 7. PROCEDURE: Retrieve full receipt details for one sale
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_get_sale_details (
    IN p_sale_id INT UNSIGNED
)
BEGIN
    IF p_sale_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale ID is required';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM Sales WHERE sale_id = p_sale_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale not found';
    END IF;

    SELECT sale_id,
           sale_date,
           customer_id,
           full_name,
           item_count,
           total_units,
           total_amount
      FROM vw_sales_summary
     WHERE sale_id = p_sale_id;

    SELECT sale_item_id,
           product_id,
           product_name,
           category,
           quantity,
           unit_price,
           line_total
      FROM vw_customer_purchase_history
     WHERE sale_id = p_sale_id
     ORDER BY sale_item_id ASC;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- 8. VIEWS (Product stock, sales summary, purchase history)
-- ---------------------------------------------------------------------

CREATE VIEW vw_product_stock_status AS
SELECT p.product_id,
       p.product_name,
       p.category,
       p.unit_price,
       p.stock_quantity,
       CASE
           WHEN p.stock_quantity = 0  THEN 'OUT OF STOCK'
           WHEN p.stock_quantity <= 10 THEN 'LOW STOCK'
           ELSE 'IN STOCK'
       END AS stock_status
  FROM Products p;

CREATE VIEW vw_sales_summary AS
SELECT s.sale_id,
       s.sale_date,
       s.customer_id,
       c.full_name,
       c.phone,
       COUNT(si.sale_item_id)       AS item_count,
       COALESCE(SUM(si.quantity), 0) AS total_units,
       s.total_amount
  FROM Sales s
  JOIN Customers c
    ON c.customer_id = s.customer_id
  LEFT JOIN Sale_Items si
    ON si.sale_id = s.sale_id
 GROUP BY s.sale_id,
          s.sale_date,
          s.customer_id,
          c.full_name,
          c.phone,
          s.total_amount;

CREATE VIEW vw_customer_purchase_history AS
SELECT s.sale_id,
       s.sale_date,
       s.customer_id,
       c.full_name,
       c.phone,
       si.sale_item_id,
       si.product_id,
       p.product_name,
       p.category,
       si.quantity,
       si.unit_price,
       si.line_total,
       s.total_amount AS sale_total_amount
  FROM Sales s
  JOIN Customers c
    ON c.customer_id = s.customer_id
  JOIN Sale_Items si
    ON si.sale_id = s.sale_id
  JOIN Products p
    ON p.product_id = si.product_id;

CREATE VIEW vw_product_sales_summary AS
SELECT p.product_id,
       p.product_name,
       p.category,
       p.unit_price AS current_unit_price,
       p.stock_quantity,
       COUNT(si.sale_item_id)          AS times_sold,
       COALESCE(SUM(si.quantity), 0)   AS total_units_sold,
       COALESCE(SUM(si.line_total), 0) AS total_revenue
  FROM Products p
  LEFT JOIN Sale_Items si
    ON si.product_id = p.product_id
 GROUP BY p.product_id,
          p.product_name,
          p.category,
          p.unit_price,
          p.stock_quantity;
