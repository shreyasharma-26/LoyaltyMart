-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 03_sales_loyalty_integration.sql
-- Module : Sales & Loyalty Integration (Member 2 + Member 3)
-- DBMS   : MySQL 8.0.16+
--
-- Purpose
--   1. Safely inspect Loyalty_Transactions for orphaned sale_ids before
--      adding the deferred foreign key fk_loyalty_txn_sale -> Sales(sale_id).
--      Never deletes existing transactions or fabricates Sales rows.
--   2. Upgrade sp_award_sale_points so it validates the committed Sales row
--      (existence, customer ownership, eligible amount <= total_amount).
--   3. Provide sp_complete_sale (non-nested sequential orchestration of
--      sp_record_sale + sp_award_sale_points) and sp_retry_sale_points
--      for safe recovery if a committed sale's loyalty step fails.
--
-- Critical Transaction Design (MySQL 8.0)
--   * MySQL does not support true nested transactions: issuing START
--     TRANSACTION inside an active transaction implicitly commits the
--     outer transaction.
--   * Therefore, sp_complete_sale intentionally opens NO outer
--     transaction. Instead, it coordinates two independent atomic units:
--       Phase A: CALL sp_record_sale(...)
--                Commits Sales header, Sale_Items, and Products stock
--                deductions atomically (or rolls back completely on error).
--       Phase B: CALL sp_award_sale_points(...)
--                Commits Loyalty_Transactions ('EARN') and
--                Loyalty_Accounts balance increment atomically (or rolls
--                back only Phase B on error).
--   * If Phase B fails after Phase A commits, the sale is preserved,
--     p_loyalty_status returns 'PENDING_RETRY' with a SQL warning, the
--     sale appears as 'PENDING_AWARD' in vw_sale_loyalty_details, and
--     sp_retry_sale_points(p_sale_id, @pts) can safely retry awarding
--     points later without risking duplicates (enforced by
--     uq_loyalty_txn_sale_type).
--
-- Run order: AFTER
--   1. 01_customers_loyalty_schema.sql
--   2. 02_products_sales_schema.sql
--   3. 02_products_sales_logic.sql
--   4. 03_rewards_loyalty_transactions_schema.sql
--   5. 03_rewards_loyalty_logic.sql
--   (and BEFORE 04_reports_views.sql and 05_integration_tests.sql)
-- =====================================================================

USE loyaltymart;

DROP PROCEDURE IF EXISTS sp_migrate_loyalty_sales_fk;
DROP PROCEDURE IF EXISTS sp_retry_sale_points;
DROP PROCEDURE IF EXISTS sp_complete_sale;
DROP PROCEDURE IF EXISTS sp_award_sale_points;

DELIMITER $$

-- ---------------------------------------------------------------------
-- 1. SAFE MIGRATION HELPER: Inspect orphans before adding fk_loyalty_txn_sale
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_migrate_loyalty_sales_fk ()
BEGIN
    DECLARE v_fk_exists    INT UNSIGNED DEFAULT 0;
    DECLARE v_orphan_count INT UNSIGNED DEFAULT 0;

    SELECT COUNT(*)
      INTO v_fk_exists
      FROM information_schema.TABLE_CONSTRAINTS
     WHERE CONSTRAINT_SCHEMA = DATABASE()
       AND TABLE_NAME        = 'Loyalty_Transactions'
       AND CONSTRAINT_NAME   = 'fk_loyalty_txn_sale'
       AND CONSTRAINT_TYPE   = 'FOREIGN KEY';

    IF v_fk_exists = 0 THEN
        SELECT COUNT(*)
          INTO v_orphan_count
          FROM Loyalty_Transactions lt
          LEFT JOIN Sales s
            ON s.sale_id = lt.sale_id
         WHERE lt.sale_id IS NOT NULL
           AND s.sale_id IS NULL;

        IF v_orphan_count > 0 THEN
            -- Surface exact affected rows and downstream redemption exposure
            -- so an operator can reconcile safely without silent data loss.
            SELECT lt.loyalty_txn_id,
                   lt.customer_id,
                   c.full_name,
                   lt.sale_id AS orphaned_sale_id,
                   lt.txn_type,
                   lt.points,
                   lt.txn_date,
                   lt.description,
                   CASE
                       WHEN lt.sale_id >= 900000 THEN 'TEST_GENERATED (sale_id >= 900000)'
                       ELSE 'UNEXPECTED_ORPHAN'
                   END AS classification,
                   la.points_balance AS current_customer_balance,
                   (SELECT COUNT(*)
                      FROM Redemptions rd
                     WHERE rd.customer_id = lt.customer_id) AS customer_redemptions
              FROM Loyalty_Transactions lt
              LEFT JOIN Sales s
                ON s.sale_id = lt.sale_id
              JOIN Customers c
                ON c.customer_id = lt.customer_id
              JOIN Loyalty_Accounts la
                ON la.customer_id = lt.customer_id
             WHERE lt.sale_id IS NOT NULL
               AND s.sale_id IS NULL
             ORDER BY lt.loyalty_txn_id;

            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Migration halted: orphaned sale_id values found in Loyalty_Transactions. Review reported rows before adding fk_loyalty_txn_sale.';
        END IF;

        ALTER TABLE Loyalty_Transactions
            ADD CONSTRAINT fk_loyalty_txn_sale
            FOREIGN KEY (sale_id)
            REFERENCES Sales (sale_id)
            ON UPDATE RESTRICT
            ON DELETE RESTRICT;
    END IF;
END$$

DELIMITER ;

CALL sp_migrate_loyalty_sales_fk();
DROP PROCEDURE IF EXISTS sp_migrate_loyalty_sales_fk;

DELIMITER $$

-- ---------------------------------------------------------------------
-- 2. INTEGRATED PROCEDURE: Award loyalty points for a committed sale
--    Upgrades Member 3's sp_award_sale_points to verify the committed
--    Sales record (existence, customer ownership, eligible amount <=
--    sale total) while preserving signature compatibility and atomic
--    duplicate protection.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_award_sale_points (
    IN  p_customer_id     INT UNSIGNED,
    IN  p_sale_id         INT UNSIGNED,
    IN  p_eligible_amount DECIMAL(12, 2),
    OUT p_points_awarded  INT UNSIGNED
)
BEGIN
    DECLARE v_sale_customer_id INT UNSIGNED   DEFAULT NULL;
    DECLARE v_sale_total       DECIMAL(12, 2) DEFAULT NULL;
    DECLARE v_balance          INT UNSIGNED   DEFAULT NULL;
    DECLARE v_points           INT UNSIGNED   DEFAULT 0;
    DECLARE v_already_awarded  INT UNSIGNED   DEFAULT 0;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SET p_points_awarded = NULL;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Loyalty points have already been awarded for this sale';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET p_points_awarded = NULL;
        RESIGNAL;
    END;

    IF p_customer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer ID is required';
    END IF;
    IF p_sale_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale ID is required';
    END IF;
    IF p_eligible_amount IS NULL OR p_eligible_amount < 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Eligible purchase amount cannot be NULL or negative';
    END IF;

    SET v_points = fn_calculate_points(p_eligible_amount);

    START TRANSACTION;
        -- Verify the committed sale exists, belongs to p_customer_id, and
        -- cannot be awarded points on an inflated eligible amount.
        SELECT customer_id, total_amount
          INTO v_sale_customer_id, v_sale_total
          FROM Sales
         WHERE sale_id = p_sale_id
         FOR SHARE;

        IF v_sale_customer_id IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale not found';
        END IF;

        IF v_sale_customer_id <> p_customer_id THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Sale does not belong to the specified customer';
        END IF;

        IF p_eligible_amount > v_sale_total THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Eligible purchase amount cannot exceed sale total amount';
        END IF;

        -- Lock loyalty account row to serialize concurrent balance updates.
        SELECT points_balance
          INTO v_balance
          FROM Loyalty_Accounts
         WHERE customer_id = p_customer_id
         FOR UPDATE;

        IF v_balance IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Loyalty account not found for customer';
        END IF;

        -- Non-locking pre-check avoids InnoDB gap locks; uq_loyalty_txn_sale_type
        -- + the 1062 handler enforce uniqueness across concurrent sessions.
        SELECT COUNT(*)
          INTO v_already_awarded
          FROM Loyalty_Transactions
         WHERE sale_id  = p_sale_id
           AND txn_type = 'EARN';

        IF v_already_awarded > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Loyalty points have already been awarded for this sale';
        END IF;

        IF v_points > 0 THEN
            INSERT INTO Loyalty_Transactions
                (customer_id, sale_id, reward_id, txn_type, points, description)
            VALUES
                (p_customer_id, p_sale_id, NULL, 'EARN', v_points,
                 CONCAT('Earned ', v_points, ' pts on sale #', p_sale_id,
                        ' (INR ', FORMAT(p_eligible_amount, 2), ')'));

            UPDATE Loyalty_Accounts
               SET points_balance = points_balance + v_points
             WHERE customer_id = p_customer_id;
        END IF;

        SET p_points_awarded = v_points;
    COMMIT;
END$$

-- ---------------------------------------------------------------------
-- 3. INTEGRATED ORCHESTRATOR: Complete sale and earn loyalty points
--    Reuses sp_record_sale (Member 2) and sp_award_sale_points (Member 3)
--    sequentially with NO outer transaction so neither unit causes an
--    implicit commit inside the other.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_complete_sale (
    IN  p_customer_id    INT UNSIGNED,
    IN  p_items_json     JSON,
    OUT p_sale_id        INT UNSIGNED,
    OUT p_total_amount   DECIMAL(12, 2),
    OUT p_points_awarded INT UNSIGNED,
    OUT p_loyalty_status VARCHAR(30),
    OUT p_status_message VARCHAR(255)
)
BEGIN
    DECLARE v_warn_msg VARCHAR(120) DEFAULT NULL;

    SET p_sale_id        = NULL;
    SET p_total_amount   = NULL;
    SET p_points_awarded = NULL;
    SET p_loyalty_status = 'NOT_STARTED';
    SET p_status_message = NULL;

    -- Phase A: Atomic sale header, sale items, stock deduction, and total.
    -- Errors here propagate directly (RESIGNAL inside sp_record_sale).
    CALL sp_record_sale(p_customer_id, p_items_json, p_sale_id);

    SELECT total_amount
      INTO p_total_amount
      FROM Sales
     WHERE sale_id = p_sale_id;

    -- Phase B: Atomic loyalty points award for the committed sale.
    -- Scoped handler preserves the committed sale if loyalty awarding fails.
    BEGIN
        DECLARE v_err_msg TEXT DEFAULT '';
        DECLARE EXIT HANDLER FOR SQLEXCEPTION
        BEGIN
            GET DIAGNOSTICS CONDITION 1 v_err_msg = MESSAGE_TEXT;
            SET p_points_awarded = NULL;
            SET p_loyalty_status = 'PENDING_RETRY';
            SET p_status_message = LEFT(
                CONCAT('Sale #', p_sale_id, ' committed (INR ',
                       COALESCE(FORMAT(p_total_amount, 2), '0.00'),
                       '), loyalty award failed: ',
                       COALESCE(v_err_msg, 'Unknown error')),
                255
            );
        END;

        CALL sp_award_sale_points(p_customer_id, p_sale_id, p_total_amount, p_points_awarded);

        IF p_points_awarded > 0 THEN
            SET p_loyalty_status = 'AWARDED';
            SET p_status_message = CONCAT(
                'Sale #', p_sale_id, ' completed; ',
                p_points_awarded, ' loyalty point(s) awarded.'
            );
        ELSE
            SET p_loyalty_status = 'NOT_ELIGIBLE';
            SET p_status_message = CONCAT(
                'Sale #', p_sale_id,
                ' completed; total below INR 100.00 (0 points earned).'
            );
        END IF;
    END;

    IF p_loyalty_status = 'PENDING_RETRY' THEN
        SET v_warn_msg = LEFT(p_status_message, 120);
        SIGNAL SQLSTATE '01000' SET MESSAGE_TEXT = v_warn_msg;
    END IF;
END$$

-- ---------------------------------------------------------------------
-- 4. RECOVERY PROCEDURE: Retry loyalty point award for a committed sale
--    Safe to call for any sale flagged 'PENDING_AWARD' in
--    vw_sale_loyalty_details. Duplicate awards are blocked by
--    sp_award_sale_points and uq_loyalty_txn_sale_type.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_retry_sale_points (
    IN  p_sale_id        INT UNSIGNED,
    OUT p_points_awarded INT UNSIGNED
)
BEGIN
    DECLARE v_customer_id  INT UNSIGNED   DEFAULT NULL;
    DECLARE v_total_amount DECIMAL(12, 2) DEFAULT NULL;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    SET p_points_awarded = NULL;

    IF p_sale_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale ID is required';
    END IF;

    SELECT customer_id, total_amount
      INTO v_customer_id, v_total_amount
      FROM Sales
     WHERE sale_id = p_sale_id;

    IF v_customer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Sale not found';
    END IF;

    CALL sp_award_sale_points(v_customer_id, p_sale_id, v_total_amount, p_points_awarded);
END$$

DELIMITER ;
