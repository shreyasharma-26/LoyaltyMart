-- =====================================================================
-- File   : 01_customers_loyalty_tests.sql
-- Module : Customers and Loyalty Accounts   (Member 1 - ARMAAN KHAN)
-- Purpose: Success, invalid-input and boundary tests for this module,
--          plus verification queries.
--
-- Run after 01_customers_loyalty_schema.sql and
--           01_customers_loyalty_data.sql.
--
-- How it works: tests that SHOULD fail are run through the helper
-- procedure test_expect_error, which catches the error and records
-- PASS. This lets the whole file run without stopping. All results
-- are collected in the temporary table test_results and printed at
-- the end.
-- =====================================================================

USE loyaltymart;

DROP TEMPORARY TABLE IF EXISTS test_results;
CREATE TEMPORARY TABLE test_results (
    test_no   INT AUTO_INCREMENT PRIMARY KEY,
    test_name VARCHAR(120) NOT NULL,
    result    VARCHAR(4)   NOT NULL,      -- PASS / FAIL
    detail    VARCHAR(255) NULL
);

DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;

DELIMITER $$

-- Runs p_sql; PASS if it raises an error, FAIL if it succeeds.
CREATE PROCEDURE test_expect_error (IN p_name VARCHAR(120), IN p_sql TEXT)
BEGIN
    DECLARE v_msg TEXT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        GET DIAGNOSTICS CONDITION 1 v_msg = MESSAGE_TEXT;
        INSERT INTO test_results (test_name, result, detail)
        VALUES (p_name, 'PASS', CONCAT('Rejected: ', LEFT(v_msg, 200)));
    END;

    SET @test_sql = p_sql;
    PREPARE stmt FROM @test_sql;
    EXECUTE stmt;
    DEALLOCATE PREPARE stmt;

    INSERT INTO test_results (test_name, result, detail)
    VALUES (p_name, 'FAIL', 'Statement was accepted but should have failed');
END$$

-- Records PASS when p_condition is true.
CREATE PROCEDURE test_check (IN p_name VARCHAR(120), IN p_condition BOOLEAN)
BEGIN
    INSERT INTO test_results (test_name, result, detail)
    VALUES (p_name, IF(p_condition, 'PASS', 'FAIL'), NULL);
END$$

DELIMITER ;

-- Counts before the failure tests, to prove nothing partial is left.
SELECT COUNT(*) INTO @customers_before FROM Customers;
SELECT COUNT(*) INTO @accounts_before  FROM Loyalty_Accounts;

-- ---------------------------------------------------------------------
-- A. SUCCESS CASES
-- ---------------------------------------------------------------------

-- A1. Add a customer -> customer row AND loyalty account are created.
CALL sp_add_customer('Test Customer One', '9111111111', 'test.one@example.com', @new_id);
CALL test_check('A1 new customer created',
     (SELECT COUNT(*) FROM Customers WHERE customer_id = @new_id) = 1);
CALL test_check('A1 loyalty account created automatically',
     (SELECT COUNT(*) FROM Loyalty_Accounts WHERE customer_id = @new_id) = 1);
CALL test_check('A1 new account starts with 0 points',
     fn_get_points_balance(@new_id) = 0);
CALL test_check('A1 registration_date defaults to today',
     (SELECT registration_date FROM Customers WHERE customer_id = @new_id) = CURRENT_DATE);

-- A2. Email is optional.
CALL sp_add_customer('Test No Email', '9111111112', NULL, @no_email_id);
CALL test_check('A2 customer without email accepted',
     (SELECT email IS NULL FROM Customers WHERE customer_id = @no_email_id));

-- A3. Update contact details; NULL keeps the old value.
CALL sp_update_customer(@new_id, NULL, '9111111113', NULL);
CALL test_check('A3 phone updated, name/email kept',
     (SELECT phone = '9111111113' AND full_name = 'Test Customer One'
             AND email = 'test.one@example.com'
        FROM Customers WHERE customer_id = @new_id));

-- A4. Search by phone, by name part, by ID.
CALL sp_search_customer(NULL, '9000000001', NULL);
CALL sp_search_customer(NULL, NULL, 'Kapoor');
CALL sp_search_customer(@new_id, NULL, NULL);

-- A5. Balance retrieval through procedure, function and view.
CALL sp_get_customer_balance(@new_id);
CALL test_check('A5 view shows the same balance as the function',
     (SELECT points_balance FROM vw_customer_profile WHERE customer_id = @new_id)
     = fn_get_points_balance(@new_id));
CALL test_check('A5 function returns NULL for unknown customer',
     fn_get_points_balance(999999) IS NULL);

-- A6. Every customer has exactly one loyalty account (1:1 check).
CALL test_check('A6 no customer without a loyalty account',
     (SELECT COUNT(*) FROM Customers c
        LEFT JOIN Loyalty_Accounts la ON la.customer_id = c.customer_id
       WHERE la.customer_id IS NULL) = 0);

-- ---------------------------------------------------------------------
-- B. INVALID INPUT CASES (each must be rejected)
-- ---------------------------------------------------------------------

SELECT COUNT(*) INTO @customers_before FROM Customers;
SELECT COUNT(*) INTO @accounts_before  FROM Loyalty_Accounts;

CALL test_expect_error('B1 duplicate phone rejected',
     "CALL sp_add_customer('Dup Phone', '9000000001', 'dup.phone@example.com', @x)");
CALL test_expect_error('B2 duplicate email rejected',
     "CALL sp_add_customer('Dup Email', '9111111120', 'aarav.mehta@example.com', @x)");
CALL test_expect_error('B3 missing (NULL) name rejected',
     "CALL sp_add_customer(NULL, '9111111121', NULL, @x)");
CALL test_expect_error('B4 blank name rejected',
     "CALL sp_add_customer('   ', '9111111122', NULL, @x)");
CALL test_expect_error('B5 missing phone rejected',
     "CALL sp_add_customer('No Phone', NULL, NULL, @x)");
CALL test_expect_error('B6 non-numeric phone rejected',
     "CALL sp_add_customer('Bad Phone', '98765abcde', NULL, @x)");
CALL test_expect_error('B7 invalid email format rejected',
     "CALL sp_add_customer('Bad Email', '9111111123', 'not-an-email', @x)");
CALL test_expect_error('B8 update of unknown customer rejected',
     "CALL sp_update_customer(999999, 'Nobody', NULL, NULL)");
CALL test_expect_error('B9 update to another customer''s phone rejected',
     "CALL sp_update_customer(1, NULL, '9000000002', NULL)");
CALL test_expect_error('B10 loyalty account for unknown customer rejected (FK)',
     "INSERT INTO Loyalty_Accounts (customer_id) VALUES (999999)");
CALL test_expect_error('B11 second loyalty account for same customer rejected (PK)',
     "INSERT INTO Loyalty_Accounts (customer_id) VALUES (1)");
CALL test_expect_error('B12 negative points balance rejected',
     "UPDATE Loyalty_Accounts SET points_balance = -5 WHERE customer_id = 1");
CALL test_expect_error('B13 deleting a customer with an account rejected (history kept)',
     "DELETE FROM Customers WHERE customer_id = 1");
CALL test_expect_error('B14 balance of unknown customer rejected',
     "CALL sp_get_customer_balance(999999)");

-- No partial rows were left behind by any failed call.
CALL test_check('B no partial customers left after failures',
     (SELECT COUNT(*) FROM Customers) = @customers_before);
CALL test_check('B no partial accounts left after failures',
     (SELECT COUNT(*) FROM Loyalty_Accounts) = @accounts_before);

-- ---------------------------------------------------------------------
-- C. BOUNDARY CASES
-- ---------------------------------------------------------------------

-- C1. Shortest valid name (1 character) is accepted.
CALL sp_add_customer('Z', '9111111130', NULL, @short_id);
CALL test_check('C1 one-character name accepted',
     (SELECT COUNT(*) FROM Customers WHERE customer_id = @short_id) = 1);

-- C2. Phone must be exactly 10 digits.
CALL test_expect_error('C2 9-digit phone rejected',
     "CALL sp_add_customer('Short Phone', '911111113', NULL, @x)");
CALL test_expect_error('C3 11-digit phone rejected',
     "CALL sp_add_customer('Long Phone', '91111111311', NULL, @x)");

-- C4. Name of exactly 100 characters accepted; 101 rejected.
CALL sp_add_customer(REPEAT('A', 100), '9111111131', NULL, @long_id);
CALL test_check('C4 100-character name accepted',
     (SELECT CHAR_LENGTH(full_name) FROM Customers WHERE customer_id = @long_id) = 100);
CALL test_expect_error('C5 101-character name rejected',
     CONCAT("CALL sp_add_customer('", REPEAT('A', 101), "', '9111111132', NULL, @x)"));

-- C6. Balance of 0 is allowed (lowest valid value).
CALL test_check('C6 zero balance is valid',
     fn_get_points_balance(@short_id) = 0);

-- C7. Several customers may have no email (UNIQUE allows many NULLs).
CALL test_check('C7 multiple NULL emails allowed',
     (SELECT COUNT(*) FROM Customers WHERE email IS NULL) >= 2);

-- ---------------------------------------------------------------------
-- D. RESULTS AND VERIFICATION
-- ---------------------------------------------------------------------

SELECT * FROM test_results ORDER BY test_no;

SELECT SUM(result = 'PASS') AS passed,
       SUM(result = 'FAIL') AS failed,
       COUNT(*)             AS total
  FROM test_results;

-- Final state of this module.
SELECT * FROM vw_customer_profile ORDER BY customer_id;

-- Clean up test-only helpers (test customers are kept; rebuild the
-- database from the scripts for a clean demo).
DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;
