-- =====================================================================
-- File   : 01_customers_loyalty_data.sql
-- Module : Customers and Loyalty Accounts   (Member 1 - ARMAAN KHAN)
-- Purpose: Fictional sample customers. All names, phone numbers and
--          emails are made up for demonstration only.
--
-- Every customer is added through sp_add_customer, so each one gets
-- a loyalty account in the same transaction. Balances start at 0;
-- points are credited later by the sales/loyalty modules.
-- Run after 01_customers_loyalty_schema.sql on a fresh database.
-- =====================================================================

USE loyaltymart;

CALL sp_add_customer('Aarav Mehta',    '9000000001', 'aarav.mehta@example.com',   @id);
CALL sp_add_customer('Diya Kapoor',    '9000000002', 'diya.kapoor@example.com',   @id);
CALL sp_add_customer('Kabir Singh',    '9000000003', 'kabir.singh@example.com',   @id);
CALL sp_add_customer('Meera Iyer',     '9000000004', NULL,                        @id);
CALL sp_add_customer('Rohan Verma',    '9000000005', 'rohan.verma@example.com',   @id);
CALL sp_add_customer('Ananya Rao',     '9000000006', 'ananya.rao@example.com',    @id);
CALL sp_add_customer('Vihaan Gupta',   '9000000007', NULL,                        @id);
CALL sp_add_customer('Ishita Nair',    '9000000008', 'ishita.nair@example.com',   @id);
CALL sp_add_customer('Arjun Malhotra', '9000000009', 'arjun.m@example.com',       @id);
CALL sp_add_customer('Sara Fernandes', '9000000010', 'sara.fernandes@example.com', @id);

-- Quick check: 10 customers, 10 accounts, all balances 0.
SELECT COUNT(*) AS customers FROM Customers;
SELECT COUNT(*) AS accounts, SUM(points_balance) AS total_points FROM Loyalty_Accounts;
