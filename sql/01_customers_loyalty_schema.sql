-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 01_customers_loyalty_schema.sql
-- Module : Customers and Loyalty Accounts   (Member 1 - ARMAAN KHAN)
-- DBMS   : MySQL 8.0.16+ (CHECK constraints are enforced from 8.0.16)
--
-- Contents
--   1. Tables     : Customers, Loyalty_Accounts
--   2. Indexes    : lookup index on customer name
--   3. Procedures : sp_add_customer, sp_update_customer,
--                   sp_search_customer, sp_get_customer_balance
--   4. Function   : fn_get_points_balance
--   5. View       : vw_customer_profile
--
-- Design notes (for viva)
--   * Every customer has exactly ONE loyalty account (1:1). The account
--     uses customer_id as both its PRIMARY KEY and FOREIGN KEY, which
--     guarantees the 1:1 relationship at the database level.
--   * A new customer and their loyalty account are created together
--     inside ONE transaction (sp_add_customer). If either INSERT fails,
--     both are rolled back, so there is never a customer without an
--     account.
--   * points_balance starts at 0. It is only changed by the point
--     earning / redemption logic in the Loyalty_Transactions module
--     (Member 3 - Tushar). This module never edits it directly.
--   * points_balance has CHECK (>= 0), so a balance can never become
--     negative even if a later procedure has a bug.
--   * Customers are not deleted (ON DELETE RESTRICT), so that sales and
--     loyalty history stay available for audit.
--
-- Run order: after 00_create_database.sql (or the USE line below),
--            and BEFORE the products/sales and rewards modules, because
--            their tables reference Customers(customer_id).
-- =====================================================================

CREATE DATABASE IF NOT EXISTS loyaltymart;
USE loyaltymart;

-- Re-runnable during development. Drop the child first (FK order).
-- NOTE: on an integrated database, the other modules' tables also
-- reference Customers, so drop those first (or rebuild from scratch).
DROP VIEW      IF EXISTS vw_customer_profile;
DROP PROCEDURE IF EXISTS sp_add_customer;
DROP PROCEDURE IF EXISTS sp_update_customer;
DROP PROCEDURE IF EXISTS sp_search_customer;
DROP PROCEDURE IF EXISTS sp_get_customer_balance;
DROP FUNCTION  IF EXISTS fn_get_points_balance;
DROP TABLE     IF EXISTS Loyalty_Accounts;
DROP TABLE     IF EXISTS Customers;

-- ---------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------

CREATE TABLE Customers (
    customer_id       INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    full_name         VARCHAR(100)  NOT NULL,
    phone             CHAR(10)      NOT NULL,
    email             VARCHAR(100)  NULL,            -- optional
    registration_date DATE          NOT NULL DEFAULT (CURRENT_DATE),

    CONSTRAINT pk_customers        PRIMARY KEY (customer_id),
    CONSTRAINT uq_customers_phone  UNIQUE (phone),
    CONSTRAINT uq_customers_email  UNIQUE (email),   -- NULLs allowed, many
    CONSTRAINT chk_customers_name  CHECK (CHAR_LENGTH(TRIM(full_name)) > 0),
    CONSTRAINT chk_customers_phone CHECK (phone REGEXP '^[0-9]{10}$'),
    CONSTRAINT chk_customers_email CHECK (email IS NULL OR email LIKE '%_@_%._%')
) ENGINE = InnoDB;

CREATE TABLE Loyalty_Accounts (
    customer_id     INT UNSIGNED NOT NULL,
    points_balance  INT UNSIGNED NOT NULL DEFAULT 0,
    created_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_loyalty_accounts PRIMARY KEY (customer_id),
    CONSTRAINT fk_loyalty_customer FOREIGN KEY (customer_id)
        REFERENCES Customers (customer_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT chk_loyalty_balance CHECK (points_balance >= 0)
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 2. INDEXES
--    phone and email already have UNIQUE indexes. Add one for name
--    search, which customer lookup uses often.
-- ---------------------------------------------------------------------

CREATE INDEX idx_customers_name ON Customers (full_name);

-- ---------------------------------------------------------------------
-- 3. PROCEDURES AND FUNCTION
-- ---------------------------------------------------------------------

DELIMITER $$

-- Register a customer AND open their loyalty account atomically.
-- OUT p_customer_id returns the new ID.
CREATE PROCEDURE sp_add_customer (
    IN  p_full_name VARCHAR(100),
    IN  p_phone     CHAR(10),
    IN  p_email     VARCHAR(100),
    OUT p_customer_id INT UNSIGNED
)
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;            -- pass the original error to the caller
    END;

    IF p_full_name IS NULL OR CHAR_LENGTH(TRIM(p_full_name)) = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer name is required';
    END IF;
    IF p_phone IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer phone is required';
    END IF;

    START TRANSACTION;
        INSERT INTO Customers (full_name, phone, email)
        VALUES (TRIM(p_full_name), p_phone, NULLIF(TRIM(p_email), ''));

        SET p_customer_id = LAST_INSERT_ID();

        INSERT INTO Loyalty_Accounts (customer_id) VALUES (p_customer_id);
    COMMIT;
END$$

-- Update contact details. Pass NULL for a field to keep its old value.
-- The loyalty balance is deliberately NOT editable here.
CREATE PROCEDURE sp_update_customer (
    IN p_customer_id INT UNSIGNED,
    IN p_full_name   VARCHAR(100),
    IN p_phone       CHAR(10),
    IN p_email       VARCHAR(100)
)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM Customers WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer not found';
    END IF;

    UPDATE Customers
       SET full_name = COALESCE(TRIM(p_full_name), full_name),
           phone     = COALESCE(p_phone, phone),
           email     = COALESCE(NULLIF(TRIM(p_email), ''), email)
     WHERE customer_id = p_customer_id;
END$$

-- Search by ID, exact phone, or part of the name (any may be NULL).
CREATE PROCEDURE sp_search_customer (
    IN p_customer_id INT UNSIGNED,
    IN p_phone       CHAR(10),
    IN p_name_part   VARCHAR(100)
)
BEGIN
    SELECT customer_id, full_name, phone, email,
           registration_date, points_balance
      FROM vw_customer_profile
     WHERE (p_customer_id IS NULL OR customer_id = p_customer_id)
       AND (p_phone       IS NULL OR phone = p_phone)
       AND (p_name_part   IS NULL OR full_name LIKE CONCAT('%', p_name_part, '%'))
     ORDER BY customer_id;
END$$

-- Reusable calculation: current points of a customer (NULL if unknown).
CREATE FUNCTION fn_get_points_balance (p_customer_id INT UNSIGNED)
RETURNS INT UNSIGNED
READS SQL DATA
BEGIN
    DECLARE v_balance INT UNSIGNED DEFAULT NULL;

    SELECT points_balance INTO v_balance
      FROM Loyalty_Accounts
     WHERE customer_id = p_customer_id;

    RETURN v_balance;
END$$

-- Customer-level balance retrieval with a clear error for bad IDs.
CREATE PROCEDURE sp_get_customer_balance (IN p_customer_id INT UNSIGNED)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM Loyalty_Accounts WHERE customer_id = p_customer_id) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Loyalty account not found';
    END IF;

    SELECT c.customer_id, c.full_name, la.points_balance
      FROM Customers c
      JOIN Loyalty_Accounts la ON la.customer_id = c.customer_id
     WHERE c.customer_id = p_customer_id;
END$$

DELIMITER ;

-- ---------------------------------------------------------------------
-- 4. VIEW: customer profile with current points
--    (sp_search_customer reads from this view; MySQL resolves it when
--     the procedure runs, so creating the view after it is fine.)
-- ---------------------------------------------------------------------

CREATE VIEW vw_customer_profile AS
SELECT c.customer_id,
       c.full_name,
       c.phone,
       c.email,
       c.registration_date,
       la.points_balance,
       la.created_at AS account_created_at
  FROM Customers c
  JOIN Loyalty_Accounts la ON la.customer_id = c.customer_id;
