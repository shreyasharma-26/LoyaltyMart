-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 02_products_sales_schema.sql
-- Module : Products, Sales & Purchase History (Member 2 - Shreya Sharma)
-- DBMS   : MySQL 8.0.16+ (CHECK constraints are enforced from 8.0.16)
--
-- Contents
--   1. Tables  : Products, Sales, Sale_Items
--   2. Indexes : category, customer/date, and product lookup indexes
--
-- Design notes (for viva)
--   * Products stores the live catalogue (unit_price, stock_quantity).
--     stock_quantity uses INT UNSIGNED with CHECK (>= 0) so stock can
--     never become negative.
--   * Sales stores one receipt header per customer purchase. sale_id uses
--     INT UNSIGNED AUTO_INCREMENT to match Loyalty_Transactions.sale_id
--     in Member 3's module for the integration FK. total_amount uses
--     DECIMAL(12, 2) (never FLOAT/DOUBLE) and is derived from Sale_Items.
--   * Sale_Items stores each line item in a sale and snapshots unit_price
--     from Products at the time of purchase, so later catalogue price
--     updates never alter historical receipts.
--   * chk_sale_items_line_total enforces line_total = ROUND(quantity *
--     unit_price, 2) at the table level, preventing arbitrary totals.
--   * uq_sale_items_sale_product ensures each product appears at most
--     once per receipt (quantities for the same product combine into one
--     line item).
--   * All foreign keys use ON DELETE RESTRICT so historical products,
--     customers, and sales remain intact for audit and purchase history.
--
-- Run order: AFTER 01_customers_loyalty_schema.sql (requires database
--            loyaltymart and table Customers).
--            NOTE: If Member 3's deferred fk_loyalty_txn_sale FK has
--            already been added in an integrated database, drop that FK
--            before re-running this script.
-- =====================================================================

USE loyaltymart;

-- Re-runnable during development. Drop views, routines, and tables in
-- reverse dependency order without touching Member 1 or Member 3 tables.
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
DROP TABLE     IF EXISTS Sale_Items;
DROP TABLE     IF EXISTS Sales;
DROP TABLE     IF EXISTS Products;

-- ---------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------

CREATE TABLE Products (
    product_id     INT UNSIGNED   NOT NULL AUTO_INCREMENT,
    product_name   VARCHAR(120)   NOT NULL,
    category       VARCHAR(60)    NOT NULL,
    unit_price     DECIMAL(10, 2) NOT NULL,
    stock_quantity INT UNSIGNED   NOT NULL DEFAULT 0,
    created_at     DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_products         PRIMARY KEY (product_id),
    CONSTRAINT uq_products_name    UNIQUE (product_name),
    CONSTRAINT chk_products_name   CHECK (
        CHAR_LENGTH(TRIM(product_name)) > 0
        AND product_name REGEXP '[^[:space:]]'
    ),
    CONSTRAINT chk_products_category CHECK (
        CHAR_LENGTH(TRIM(category)) > 0
        AND category REGEXP '[^[:space:]]'
    ),
    CONSTRAINT chk_products_price  CHECK (unit_price >= 0),
    CONSTRAINT chk_products_stock  CHECK (stock_quantity >= 0)
) ENGINE = InnoDB;

CREATE TABLE Sales (
    sale_id      INT UNSIGNED   NOT NULL AUTO_INCREMENT,
    customer_id  INT UNSIGNED   NOT NULL,
    sale_date    DATETIME       NOT NULL DEFAULT CURRENT_TIMESTAMP,
    total_amount DECIMAL(12, 2) NOT NULL DEFAULT 0.00,

    CONSTRAINT pk_sales          PRIMARY KEY (sale_id),
    CONSTRAINT fk_sales_customer FOREIGN KEY (customer_id)
        REFERENCES Customers (customer_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT chk_sales_total   CHECK (total_amount >= 0)
) ENGINE = InnoDB;

CREATE TABLE Sale_Items (
    sale_item_id INT UNSIGNED   NOT NULL AUTO_INCREMENT,
    sale_id      INT UNSIGNED   NOT NULL,
    product_id   INT UNSIGNED   NOT NULL,
    quantity     INT UNSIGNED   NOT NULL,
    unit_price   DECIMAL(10, 2) NOT NULL,
    line_total   DECIMAL(12, 2) NOT NULL,

    CONSTRAINT pk_sale_items             PRIMARY KEY (sale_item_id),
    CONSTRAINT fk_sale_items_sale        FOREIGN KEY (sale_id)
        REFERENCES Sales (sale_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT fk_sale_items_product     FOREIGN KEY (product_id)
        REFERENCES Products (product_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT uq_sale_items_sale_product UNIQUE (sale_id, product_id),
    CONSTRAINT chk_sale_items_qty         CHECK (quantity > 0),
    CONSTRAINT chk_sale_items_price       CHECK (unit_price >= 0),
    CONSTRAINT chk_sale_items_line_total  CHECK (line_total = ROUND(quantity * unit_price, 2))
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 2. INDEXES
--    (uq_products_name and uq_sale_items_sale_product already create
--     backing unique indexes.)
-- ---------------------------------------------------------------------

CREATE INDEX idx_products_category   ON Products (category);
CREATE INDEX idx_sales_customer_date ON Sales (customer_id, sale_date);
CREATE INDEX idx_sales_date          ON Sales (sale_date);
CREATE INDEX idx_sale_items_product  ON Sale_Items (product_id);
