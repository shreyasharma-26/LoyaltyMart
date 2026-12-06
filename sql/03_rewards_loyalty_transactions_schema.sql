-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 03_rewards_loyalty_transactions_schema.sql
-- Module : Rewards, Redemptions & Loyalty Transactions (Member 3 - Tushar)
-- DBMS   : MySQL 8.0.16+ (CHECK constraints are enforced from 8.0.16)
--
-- Contents
--   1. Tables  : Rewards, Redemptions, Loyalty_Transactions
--   2. Indexes : lookup and reporting indexes on rewards, redemptions,
--                and ledger transactions
--
-- Design notes (for viva)
--   * Points conversion policy (agreed by team):
--     1 whole point for every INR 100 of eligible purchase amount,
--     calculated as FLOOR(amount / 100).
--   * Rewards.points_required, Redemptions.points_used, and
--     Loyalty_Transactions.points use INT UNSIGNED with CHECK (> 0) so
--     every reward has a positive point cost and every ledger entry
--     represents a positive credit ('EARN') or debit ('REDEEM').
--   * Redemptions.points_used stores a snapshot of points_required at
--     the moment of redemption, so later edits to a reward's point cost
--     do not alter historical redemption records.
--   * Loyalty_Transactions is an append-only audit ledger. Every point
--     credit or debit must be recorded here alongside updating
--     Loyalty_Accounts.points_balance inside the same transaction.
--   * Duplicate point award prevention:
--     uq_loyalty_txn_sale_type UNIQUE (sale_id, txn_type) guarantees at
--     the database level that the same sale_id cannot receive more than
--     one 'EARN' transaction, while still allowing multiple 'REDEEM'
--     rows where sale_id IS NULL.
--   * Deferred Sales FK (Member 2 dependency):
--     Loyalty_Transactions.sale_id is created as INT UNSIGNED NULL now
--     because Member 2's Sales table does not exist yet. Once
--     02_products_sales_schema.sql is implemented, run in integration:
--       ALTER TABLE Loyalty_Transactions
--           ADD CONSTRAINT fk_loyalty_txn_sale
--           FOREIGN KEY (sale_id) REFERENCES Sales (sale_id)
--           ON UPDATE CASCADE
--           ON DELETE RESTRICT;
--
-- Run order: AFTER 01_customers_loyalty_schema.sql (requires database
--            loyaltymart and tables Customers, Loyalty_Accounts).
-- =====================================================================

USE loyaltymart;

-- Re-runnable during development without touching Member 1's tables.
-- Drop Member 3 views, routines, and tables in reverse dependency order.
DROP VIEW      IF EXISTS vw_reward_redemption_summary;
DROP VIEW      IF EXISTS vw_redemption_history;
DROP VIEW      IF EXISTS vw_loyalty_transaction_ledger;
DROP VIEW      IF EXISTS vw_customer_loyalty_summary;
DROP PROCEDURE IF EXISTS sp_redeem_reward;
DROP PROCEDURE IF EXISTS sp_award_sale_points;
DROP FUNCTION  IF EXISTS fn_calculate_points;
DROP TABLE     IF EXISTS Loyalty_Transactions;
DROP TABLE     IF EXISTS Redemptions;
DROP TABLE     IF EXISTS Rewards;

-- ---------------------------------------------------------------------
-- 1. TABLES
-- ---------------------------------------------------------------------

CREATE TABLE Rewards (
    reward_id       INT UNSIGNED NOT NULL AUTO_INCREMENT,
    reward_name     VARCHAR(100) NOT NULL,
    points_required INT UNSIGNED NOT NULL,
    is_active       BOOLEAN      NOT NULL DEFAULT TRUE,
    created_at      DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_rewards        PRIMARY KEY (reward_id),
    CONSTRAINT uq_rewards_name   UNIQUE (reward_name),
    CONSTRAINT chk_rewards_name  CHECK (
        CHAR_LENGTH(TRIM(reward_name)) > 0
        AND reward_name REGEXP '[^[:space:]]'
    ),
    CONSTRAINT chk_rewards_pts   CHECK (points_required > 0)
) ENGINE = InnoDB;

CREATE TABLE Redemptions (
    redemption_id   INT UNSIGNED NOT NULL AUTO_INCREMENT,
    customer_id     INT UNSIGNED NOT NULL,
    reward_id       INT UNSIGNED NOT NULL,
    points_used     INT UNSIGNED NOT NULL,
    redemption_date DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_redemptions          PRIMARY KEY (redemption_id),
    CONSTRAINT fk_redemptions_customer FOREIGN KEY (customer_id)
        REFERENCES Customers (customer_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT fk_redemptions_reward   FOREIGN KEY (reward_id)
        REFERENCES Rewards (reward_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT chk_redemptions_points  CHECK (points_used > 0)
) ENGINE = InnoDB;

CREATE TABLE Loyalty_Transactions (
    loyalty_txn_id INT UNSIGNED           NOT NULL AUTO_INCREMENT,
    customer_id    INT UNSIGNED           NOT NULL,
    sale_id        INT UNSIGNED           NULL,     -- FK to Sales deferred until Member 2
    reward_id      INT UNSIGNED           NULL,
    txn_type       ENUM('EARN', 'REDEEM') NOT NULL,
    points         INT UNSIGNED           NOT NULL,
    txn_date       DATETIME               NOT NULL DEFAULT CURRENT_TIMESTAMP,
    description    VARCHAR(255)           NULL,

    CONSTRAINT pk_loyalty_transactions   PRIMARY KEY (loyalty_txn_id),
    CONSTRAINT fk_loyalty_txn_customer   FOREIGN KEY (customer_id)
        REFERENCES Customers (customer_id)
        ON UPDATE CASCADE
        ON DELETE RESTRICT,
    CONSTRAINT fk_loyalty_txn_reward     FOREIGN KEY (reward_id)
        REFERENCES Rewards (reward_id)
        ON UPDATE RESTRICT
        ON DELETE RESTRICT,
    CONSTRAINT uq_loyalty_txn_sale_type  UNIQUE (sale_id, txn_type),
    CONSTRAINT chk_loyalty_txn_points    CHECK (points > 0),
    CONSTRAINT chk_loyalty_txn_refs      CHECK (
        (txn_type = 'EARN'   AND sale_id IS NOT NULL AND reward_id IS NULL)
        OR
        (txn_type = 'REDEEM' AND reward_id IS NOT NULL AND sale_id IS NULL)
    )
) ENGINE = InnoDB;

-- ---------------------------------------------------------------------
-- 2. INDEXES
--    (uq_rewards_name and uq_loyalty_txn_sale_type already create
--     backing unique indexes.)
-- ---------------------------------------------------------------------

CREATE INDEX idx_rewards_active_points     ON Rewards (is_active, points_required);
CREATE INDEX idx_redemptions_customer_date ON Redemptions (customer_id, redemption_date);
CREATE INDEX idx_redemptions_reward        ON Redemptions (reward_id);
CREATE INDEX idx_loyalty_txn_customer_date ON Loyalty_Transactions (customer_id, txn_date);
CREATE INDEX idx_loyalty_txn_reward        ON Loyalty_Transactions (reward_id);
