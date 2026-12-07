-- =====================================================================
-- File   : 02_products_sales_data.sql
-- Module : Products, Sales & Purchase History (Member 2 - Shreya Sharma)
-- Purpose: Fictional sample supermarket products across categories.
--          Includes normal-stock, low-stock, and out-of-stock items
--          for sale, stock-status, and boundary testing.
--
-- Note: Sample Sales and Sale_Items are NOT seeded directly here so
--       all sales go through sp_record_sale (keeping totals, stock
--       deductions, and Member 3 loyalty point awards consistent).
--
-- Run order: AFTER 02_products_sales_schema.sql on a fresh database.
-- =====================================================================

USE loyaltymart;

INSERT INTO Products (product_name, category, unit_price, stock_quantity) VALUES
    ('Whole Wheat Atta 5kg',        'Grains & Staples', 245.00, 40),
    ('Basmati Rice Premium 5kg',    'Grains & Staples', 520.00, 25),
    ('Toor Dal 1kg',                'Grains & Staples', 165.00, 35),
    ('Full Cream Milk 1L',          'Dairy',             68.00, 60),
    ('Farm Fresh Paneer 200g',      'Dairy',             95.00, 30),
    ('Salted Butter 500g',          'Dairy',            275.00,  5),
    ('Cold-Pressed Mustard Oil 1L', 'Oils & Spices',    190.00, 45),
    ('Turmeric Powder 200g',        'Oils & Spices',     55.00, 50),
    ('Assam Leaf Tea 500g',         'Beverages',        240.00, 20),
    ('Filter Coffee Powder 250g',   'Beverages',        180.00, 15),
    ('Masala Oats 500g',            'Breakfast & Snacks', 110.00, 30),
    ('Organic Honey 500g',          'Breakfast & Snacks', 320.00,  0);

-- Quick check: 12 products loaded across 5 categories (1 out of stock, 1 low stock).
SELECT COUNT(*) AS total_products,
       COUNT(DISTINCT category) AS categories,
       SUM(stock_quantity = 0) AS out_of_stock_items,
       SUM(stock_quantity) AS total_units_in_stock
  FROM Products;
