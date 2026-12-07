-- =====================================================================
-- File   : 02_products_sales_tests.sql
-- Module : Products, Sales & Purchase History (Member 2 - Shreya Sharma)
-- Purpose: Success, invalid-input, rollback, and boundary tests for
--          Member 2's module, plus verification queries.
--
-- Run after:
--   1. 01_customers_loyalty_schema.sql
--   2. 01_customers_loyalty_data.sql
--   3. 02_products_sales_schema.sql
--   4. 02_products_sales_data.sql
--   5. 02_products_sales_logic.sql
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

-- Look up existing Member 1 customers and Member 2 products dynamically.
SELECT customer_id INTO @cust1 FROM Customers WHERE phone = '9000000001';
SELECT customer_id INTO @cust2 FROM Customers WHERE phone = '9000000002';

SELECT product_id INTO @prod_atta   FROM Products WHERE product_name = 'Whole Wheat Atta 5kg';
SELECT product_id INTO @prod_milk   FROM Products WHERE product_name = 'Full Cream Milk 1L';
SELECT product_id INTO @prod_butter FROM Products WHERE product_name = 'Salted Butter 500g';
SELECT product_id INTO @prod_honey  FROM Products WHERE product_name = 'Organic Honey 500g';

CALL test_check('Precondition: seed customers and products exist',
     @cust1 IS NOT NULL AND @cust2 IS NOT NULL
     AND @prod_atta IS NOT NULL AND @prod_milk IS NOT NULL
     AND @prod_butter IS NOT NULL AND @prod_honey IS NOT NULL);

-- ---------------------------------------------------------------------
-- A. SUCCESS CASES
-- ---------------------------------------------------------------------

-- A1. Line total calculation function.
CALL test_check('A1 fn_calculate_line_total(245.00, 2) = 490.00',
     fn_calculate_line_total(245.00, 2) = 490.00);
CALL test_check('A1 fn_calculate_line_total(0.00, 5) = 0.00',
     fn_calculate_line_total(0.00, 5) = 0.00);

-- A2. Add a new product via sp_add_product.
CALL sp_add_product('Brown Bread 400g', 'Bakery', 45.00, 15, @prod_bread);
CALL test_check('A2 new product created',
     (SELECT COUNT(*) FROM Products WHERE product_id = @prod_bread AND stock_quantity = 15) = 1);

-- A3. Restock an existing product safely.
CALL sp_restock_product(@prod_bread, 10);
CALL test_check('A3 product stock increased by restock quantity',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_bread) = 25);

-- A4. Multi-item sale calculates line totals, sale total, and deducts stock.
SELECT stock_quantity INTO @atta_stock_start FROM Products WHERE product_id = @prod_atta;
SELECT stock_quantity INTO @milk_stock_start FROM Products WHERE product_id = @prod_milk;

SET @sale_items_a4 = CONCAT(
    '[{"product_id": ', @prod_atta, ', "quantity": 2}, ',
    ' {"product_id": ', @prod_milk, ', "quantity": 3}]'
);
CALL sp_record_sale(@cust1, @sale_items_a4, @sale1);

CALL test_check('A4 sale header created with calculated total 694.00',
     (SELECT COUNT(*) FROM Sales
       WHERE sale_id = @sale1 AND customer_id = @cust1 AND total_amount = 694.00) = 1);
CALL test_check('A4 two Sale_Items rows recorded with correct line totals',
     (SELECT COUNT(*) FROM Sale_Items WHERE sale_id = @sale1) = 2
     AND (SELECT line_total FROM Sale_Items WHERE sale_id = @sale1 AND product_id = @prod_atta) = 490.00
     AND (SELECT line_total FROM Sale_Items WHERE sale_id = @sale1 AND product_id = @prod_milk) = 204.00);
CALL test_check('A4 stock deducted for all sold products',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_atta) = @atta_stock_start - 2
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_milk) = @milk_stock_start - 3);

-- A5. Catalogue price update preserves historical sale unit_price & total.
CALL sp_update_product_price(@prod_milk, 75.00);
CALL test_check('A5 catalogue unit_price updated to 75.00',
     (SELECT unit_price FROM Products WHERE product_id = @prod_milk) = 75.00);
CALL test_check('A5 historical Sale_Items unit_price remains 68.00',
     (SELECT unit_price FROM Sale_Items WHERE sale_id = @sale1 AND product_id = @prod_milk) = 68.00
     AND (SELECT total_amount FROM Sales WHERE sale_id = @sale1) = 694.00);

-- A6. Purchase history and summary views/procedures return expected rows.
CALL sp_get_customer_purchase_history(@cust1);
CALL sp_get_sale_details(@sale1);
CALL test_check('A6 vw_customer_purchase_history reflects sale items',
     (SELECT COUNT(*) FROM vw_customer_purchase_history
       WHERE customer_id = @cust1 AND sale_id = @sale1) = 2);
CALL test_check('A6 vw_sales_summary matches Sales total',
     (SELECT total_amount FROM vw_sales_summary WHERE sale_id = @sale1) = 694.00);

-- ---------------------------------------------------------------------
-- B. INVALID INPUT & ROLLBACK CASES (each must be rejected)
-- ---------------------------------------------------------------------

SELECT COUNT(*) INTO @products_before   FROM Products;
SELECT COUNT(*) INTO @sales_before      FROM Sales;
SELECT COUNT(*) INTO @sale_items_before FROM Sale_Items;
SELECT stock_quantity INTO @atta_before   FROM Products WHERE product_id = @prod_atta;
SELECT stock_quantity INTO @butter_before FROM Products WHERE product_id = @prod_butter;

CALL test_expect_error('B1 sp_add_product rejects NULL name',
     'CALL sp_add_product(NULL, ''Dairy'', 50.00, 10, @x)');
CALL test_expect_error('B2 sp_add_product rejects blank category',
     'CALL sp_add_product(''Test Item'', ''   '', 50.00, 10, @x)');
CALL test_expect_error('B3 sp_add_product rejects negative unit price',
     'CALL sp_add_product(''Neg Price Item'', ''Dairy'', -10.00, 10, @x)');
CALL test_expect_error('B4 Products rejects negative stock_quantity',
     'INSERT INTO Products (product_name, category, unit_price, stock_quantity) VALUES (''Bad Stock'', ''Dairy'', 20.00, -1)');
CALL test_expect_error('B5 sp_add_product rejects duplicate product name',
     'CALL sp_add_product(''Whole Wheat Atta 5kg'', ''Grains & Staples'', 250.00, 10, @x)');
CALL test_expect_error('B6a sp_restock_product rejects zero restock quantity',
     CONCAT('CALL sp_restock_product(', @prod_atta, ', 0)'));
CALL test_expect_error('B6b sp_restock_product rejects unknown product ID',
     'CALL sp_restock_product(999999, 5)');
CALL test_expect_error('B7 sp_record_sale rejects unknown customer ID',
     CONCAT('CALL sp_record_sale(999999, ''[{"product_id": ', @prod_atta, ', "quantity": 1}]'', @x)'));
CALL test_expect_error('B8a sp_record_sale rejects empty JSON array',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[]'', @x)'));
CALL test_expect_error('B8b sp_record_sale rejects non-array JSON object',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''{"product_id": 1, "quantity": 1}'', @x)'));
CALL test_expect_error('B9a sp_record_sale rejects zero quantity',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": 0}]'', @x)'));
CALL test_expect_error('B9b sp_record_sale rejects negative quantity',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": -2}]'', @x)'));
CALL test_expect_error('B9c sp_record_sale rejects fractional quantity',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": 1.5}]'', @x)'));
CALL test_expect_error('B9d sp_record_sale rejects string quantity',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": "2"}]'', @x)'));
CALL test_expect_error('B10 sp_record_sale rejects unknown product ID',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": 999999, "quantity": 1}]'', @x)'));
CALL test_expect_error('B11 sp_record_sale rejects out-of-stock product',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_honey, ', "quantity": 1}]'', @x)'));
CALL test_expect_error('B12 multi-item sale rolls back completely when item 2 has insufficient stock',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": 2}, {"product_id": ', @prod_butter, ', "quantity": 999}]'', @x)'));
CALL test_expect_error('B13 duplicate product in same sale rejected and rolled back',
     CONCAT('CALL sp_record_sale(', @cust1, ', ''[{"product_id": ', @prod_atta, ', "quantity": 1}, {"product_id": ', @prod_atta, ', "quantity": 1}]'', @x)'));
CALL test_expect_error('B14 direct Sale_Items insert with wrong line_total rejected (CHECK)',
     CONCAT('INSERT INTO Sale_Items (sale_id, product_id, quantity, unit_price, line_total) ',
            'VALUES (', @sale1, ', ', @prod_bread, ', 2, 45.00, 10.00)'));
CALL test_expect_error('B15 direct Sale_Items insert with 0 quantity rejected (CHECK)',
     CONCAT('INSERT INTO Sale_Items (sale_id, product_id, quantity, unit_price, line_total) ',
            'VALUES (', @sale1, ', ', @prod_bread, ', 0, 45.00, 0.00)'));
CALL test_expect_error('B16 deleting a sold product rejected (ON DELETE RESTRICT)',
     CONCAT('DELETE FROM Products WHERE product_id = ', @prod_atta));
CALL test_expect_error('B17 deleting a sale with Sale_Items rejected (ON DELETE RESTRICT)',
     CONCAT('DELETE FROM Sales WHERE sale_id = ', @sale1));
CALL test_expect_error('B18a purchase history for unknown customer rejected',
     'CALL sp_get_customer_purchase_history(999999)');
CALL test_expect_error('B18b sale details for unknown sale rejected',
     'CALL sp_get_sale_details(999999)');

-- Rollback / atomicity verification: no partial changes left behind.
CALL test_check('B Products count unchanged after failures',
     (SELECT COUNT(*) FROM Products) = @products_before);
CALL test_check('B Sales count unchanged after failures',
     (SELECT COUNT(*) FROM Sales) = @sales_before);
CALL test_check('B Sale_Items count unchanged after failures',
     (SELECT COUNT(*) FROM Sale_Items) = @sale_items_before);
CALL test_check('B Atta stock unchanged after multi-item rollback',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_atta) = @atta_before);
CALL test_check('B Butter stock unchanged after insufficient-stock failure',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_butter) = @butter_before);

-- ---------------------------------------------------------------------
-- C. BOUNDARY CASES
-- ---------------------------------------------------------------------

-- C1. Minimum positive quantity (1) accepted.
CALL sp_record_sale(@cust2,
     CONCAT('[{"product_id": ', @prod_bread, ', "quantity": 1}]'), @sale2);
CALL test_check('C1 quantity = 1 sale accepted',
     (SELECT total_amount FROM Sales WHERE sale_id = @sale2) = 45.00
     AND (SELECT stock_quantity FROM Products WHERE product_id = @prod_bread) = 24);

-- C2. Buying exact remaining stock (5 units of Salted Butter) reduces stock to 0.
CALL sp_record_sale(@cust2,
     CONCAT('[{"product_id": ', @prod_butter, ', "quantity": 5}]'), @sale3);
CALL test_check('C2 exact remaining stock sale leaves 0 stock',
     (SELECT stock_quantity FROM Products WHERE product_id = @prod_butter) = 0
     AND (SELECT stock_status FROM vw_product_stock_status WHERE product_id = @prod_butter) = 'OUT OF STOCK');

-- C3. Zero-price promotional product (unit_price = 0.00) is valid.
CALL sp_add_product('Free Sample Sachet', 'Promotions', 0.00, 10, @prod_free);
CALL sp_record_sale(@cust2,
     CONCAT('[{"product_id": ', @prod_free, ', "quantity": 2}]'), @sale4);
CALL test_check('C3 zero-price product sale produces 0.00 total',
     (SELECT total_amount FROM Sales WHERE sale_id = @sale4) = 0.00);

-- C4. Every Sales.total_amount matches SUM(Sale_Items.line_total).
CALL test_check('C4 all Sales totals match sum of Sale_Items line_totals',
     (SELECT COUNT(*) FROM Sales s
       WHERE s.total_amount <> (
             SELECT COALESCE(SUM(si.line_total), 0.00)
               FROM Sale_Items si
              WHERE si.sale_id = s.sale_id
       )) = 0);

-- ---------------------------------------------------------------------
-- D. RESULTS AND VERIFICATION
-- ---------------------------------------------------------------------

SELECT * FROM test_results ORDER BY test_no;

SELECT SUM(result = 'PASS') AS passed,
       SUM(result = 'FAIL') AS failed,
       COUNT(*)             AS total
  FROM test_results;

-- Inspect final module views.
SELECT * FROM vw_product_stock_status ORDER BY product_id;
SELECT * FROM vw_sales_summary ORDER BY sale_id;
SELECT * FROM vw_customer_purchase_history ORDER BY sale_id, sale_item_id;
SELECT * FROM vw_product_sales_summary ORDER BY total_revenue DESC, product_id ASC;

DROP PROCEDURE IF EXISTS test_expect_error;
DROP PROCEDURE IF EXISTS test_check;
