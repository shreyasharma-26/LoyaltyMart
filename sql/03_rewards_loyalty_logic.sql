-- =====================================================================
-- Supermarket Loyalty Point & Purchase System
-- File   : 03_rewards_loyalty_logic.sql
-- Module : Rewards, Redemptions & Loyalty Transactions (Member 3 - Tushar)
-- DBMS   : MySQL 8.0+
--
-- Contents
--   1. Function   : fn_calculate_points
--   2. Procedures : sp_award_sale_points, sp_redeem_reward
--
-- Design notes (for viva)
--   * Points conversion rule: 1 whole point per INR 100 of eligible
--     purchase amount -> FLOOR(amount / 100).
--   * Atomic updates & row locking:
--     Both sp_award_sale_points and sp_redeem_reward use START
--     TRANSACTION ... COMMIT with an EXIT HANDLER FOR SQLEXCEPTION that
--     executes ROLLBACK and RESIGNAL, plus SELECT ... FOR UPDATE on
--     Loyalty_Accounts to prevent lost updates or double-spending under
--     concurrent sessions.
--   * Duplicate sale-award prevention:
--     sp_award_sale_points performs a non-locking pre-check for an
--     existing 'EARN' entry (avoiding InnoDB gap-lock deadlocks when no
--     row exists yet) and relies on uq_loyalty_txn_sale_type as the
--     authoritative concurrency safeguard, catching MySQL error 1062
--     (ER_DUP_ENTRY) to roll back and raise a clean application error.
--   * Integration note for Member 2 (Shreya):
--     sp_award_sale_points accepts (p_customer_id, p_sale_id,
--     p_eligible_amount) so it works now without Sales existing. Once
--     Sales is ready and committed, Member 2's workflow (or an
--     integration wrapper) can pass the sale's customer_id, sale_id,
--     and total_amount directly to sp_award_sale_points.
--
-- Run order: AFTER 01_customers_loyalty_schema.sql and
--            03_rewards_loyalty_transactions_schema.sql.
-- =====================================================================

USE loyaltymart;

DROP PROCEDURE IF EXISTS sp_redeem_reward;
DROP PROCEDURE IF EXISTS sp_award_sale_points;
DROP FUNCTION  IF EXISTS fn_calculate_points;

DELIMITER $$

-- ---------------------------------------------------------------------
-- 1. FUNCTION: Calculate whole-number loyalty points from an amount
--    Rule: 1 point per INR 100 -> FLOOR(amount / 100)
-- ---------------------------------------------------------------------
CREATE FUNCTION fn_calculate_points (p_eligible_amount DECIMAL(12, 2))
RETURNS INT UNSIGNED
DETERMINISTIC
NO SQL
BEGIN
    IF p_eligible_amount IS NULL OR p_eligible_amount < 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Eligible purchase amount cannot be NULL or negative';
    END IF;

    RETURN CAST(FLOOR(p_eligible_amount / 100) AS UNSIGNED);
END$$

-- ---------------------------------------------------------------------
-- 2. PROCEDURE: Award loyalty points for a completed eligible sale
--    Credits Loyalty_Accounts and appends an 'EARN' ledger row in
--    Loyalty_Transactions atomically. If eligible amount < INR 100
--    (0 points), verifies the account exists and returns 0 points
--    without inserting a 0-point ledger entry.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_award_sale_points (
    IN  p_customer_id     INT UNSIGNED,
    IN  p_sale_id         INT UNSIGNED,
    IN  p_eligible_amount DECIMAL(12, 2),
    OUT p_points_awarded  INT UNSIGNED
)
BEGIN
    DECLARE v_balance         INT UNSIGNED DEFAULT NULL;
    DECLARE v_points          INT UNSIGNED DEFAULT 0;
    DECLARE v_already_awarded INT UNSIGNED DEFAULT 0;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Loyalty points have already been awarded for this sale';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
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
        -- Lock the customer's loyalty account row so balance updates serialize cleanly.
        SELECT points_balance
          INTO v_balance
          FROM Loyalty_Accounts
         WHERE customer_id = p_customer_id
         FOR UPDATE;

        IF v_balance IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Loyalty account not found for customer';
        END IF;

        -- Non-locking pre-check avoids InnoDB gap locks (which cause deadlocks under
        -- concurrent inserts for the same sale_id); uq_loyalty_txn_sale_type + the
        -- 1062 handler enforce uniqueness across concurrent transactions.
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
-- 3. PROCEDURE: Redeem a reward for a customer
--    Validates account, active reward, and sufficient balance under row
--    locks, then deducts points, inserts Redemptions, and appends a
--    'REDEEM' ledger row in Loyalty_Transactions atomically.
-- ---------------------------------------------------------------------
CREATE PROCEDURE sp_redeem_reward (
    IN  p_customer_id   INT UNSIGNED,
    IN  p_reward_id     INT UNSIGNED,
    OUT p_redemption_id INT UNSIGNED
)
BEGIN
    DECLARE v_balance         INT UNSIGNED DEFAULT NULL;
    DECLARE v_reward_name     VARCHAR(100) DEFAULT NULL;
    DECLARE v_points_required INT UNSIGNED DEFAULT NULL;
    DECLARE v_is_active       BOOLEAN      DEFAULT NULL;

    DECLARE CONTINUE HANDLER FOR NOT FOUND BEGIN END;

    DECLARE EXIT HANDLER FOR 1062
    BEGIN
        ROLLBACK;
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Loyalty points have already been awarded for this sale';
    END;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_customer_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Customer ID is required';
    END IF;
    IF p_reward_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Reward ID is required';
    END IF;

    START TRANSACTION;
        -- Lock account row first to prevent concurrent double-spending.
        SELECT points_balance
          INTO v_balance
          FROM Loyalty_Accounts
         WHERE customer_id = p_customer_id
         FOR UPDATE;

        IF v_balance IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Loyalty account not found for customer';
        END IF;

        -- Lock reward row so active status and point cost cannot change mid-redemption.
        SELECT reward_name, points_required, is_active
          INTO v_reward_name, v_points_required, v_is_active
          FROM Rewards
         WHERE reward_id = p_reward_id
         FOR UPDATE;

        IF v_points_required IS NULL THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Reward not found';
        END IF;

        IF v_is_active = FALSE THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Reward is inactive and cannot be redeemed';
        END IF;

        IF v_balance < v_points_required THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Insufficient loyalty points balance for redemption';
        END IF;

        UPDATE Loyalty_Accounts
           SET points_balance = points_balance - v_points_required
         WHERE customer_id = p_customer_id;

        INSERT INTO Redemptions (customer_id, reward_id, points_used)
        VALUES (p_customer_id, p_reward_id, v_points_required);

        SET p_redemption_id = LAST_INSERT_ID();

        INSERT INTO Loyalty_Transactions
            (customer_id, sale_id, reward_id, txn_type, points, description)
        VALUES
            (p_customer_id, NULL, p_reward_id, 'REDEEM', v_points_required,
             CONCAT('Redeemed "', v_reward_name, '" (Redemption #', p_redemption_id, ')'));
    COMMIT;
END$$

DELIMITER ;
