# Supermarket Loyalty Point & Purchase System

## 1. Project Overview

**Project type:** Database Management System (DBMS) mini-project\
**Implementation approach:** SQL only --- no frontend, backend
application, website, mobile app, or external API\
**Suggested DBMS:** MySQL 8.0+

The **Supermarket Loyalty Point & Purchase System** is a relational
database designed to manage supermarket customers, products, sales,
customer purchase history, loyalty points earned and redeemed, and
reward transactions.

The database records customer purchases, maintains product stock,
calculates loyalty points from eligible purchases, and records
redemptions. It also provides SQL views and queries that help the
supermarket inspect sales, customer activity, stock levels, and loyalty
balances.

The aim is to demonstrate DBMS concepts through a clean, normalized
database and executable SQL objects rather than building a full software
application.

## 2. Project Scope

The project will cover:

1.  **Customer management**
    -   Store customer details.
    -   Assign a unique customer ID.
    -   Maintain customer contact information and registration date.
    -   Retrieve an individual customer's purchase and loyalty history.
2.  **Product management**
    -   Store product name, category, price, and available stock.
    -   Keep product records identifiable through a primary key.
    -   Prevent invalid prices and negative stock.
3.  **Sales and purchase history**
    -   Record each sale and the customer who made it.
    -   Store the products and quantities included in each sale.
    -   Calculate sale totals from sale items.
    -   Preserve historical purchase records for customers.
    -   Update stock when a sale is successfully recorded.
4.  **Loyalty points**
    -   Award points for eligible purchases according to a clearly
        documented project rule.
    -   Maintain each customer's available points.
    -   Record every earning and redemption event in a
        transaction/history table.
    -   Avoid silently changing or deleting historical point
        transactions.
5.  **Rewards and redemption**
    -   Define available rewards and their point costs.
    -   Check a customer's balance before redemption.
    -   Deduct points only when a redemption is valid.
    -   Record successful redemptions.
6.  **Reports**
    -   Customer purchase history.
    -   Product stock status.
    -   Sales summaries.
    -   Customer loyalty balances.
    -   Points earned and redeemed.
    -   Reward redemption history.

## 3. Technology and Boundaries

-   Use SQL in **MySQL 8.0+** (or the DBMS version specified by the
    course instructor).
-   Use SQL scripts as the project's implementation and deliverables.
-   Use primary keys, foreign keys, `UNIQUE`, `NOT NULL`, `CHECK` where
    supported, and other appropriate constraints.
-   Demonstrate stored procedures, functions, triggers, cursors/loops
    only where they add a meaningful database use case, views, and
    transactions.
-   Use sample records and test queries to demonstrate the system.
-   Do **not** create a web page, GUI, REST API, Python/Java
    application, Node project, or other application layer. This project
    is intentionally DBMS-only.

If the course environment uses a different MySQL-compatible platform or
version, verify feature support before using version-specific syntax.

## 4. Proposed Database Design

The following is the proposed logical design. The team may refine column
names and data types during implementation, but must preserve the
business rules and relationships.

  ------------------------------------------------------------------------
  Table                    Purpose                 Important fields
                                                   (suggested)
  ------------------------ ----------------------- -----------------------
  `Customers`              Customer profile        `customer_id` (PK),
                                                   `full_name`, `phone`
                                                   (unique), `email`,
                                                   `registration_date`

  `Products`               Product catalogue and   `product_id` (PK),
                           stock                   `product_name`,
                                                   `category`,
                                                   `unit_price`,
                                                   `stock_quantity`

  `Sales`                  One transaction/receipt `sale_id` (PK),
                                                   `customer_id` (FK),
                                                   `sale_date`,
                                                   `total_amount`

  `Sale_Items`             Products and quantities `sale_item_id` (PK),
                           in a sale               `sale_id` (FK),
                                                   `product_id` (FK),
                                                   `quantity`,
                                                   `unit_price`,
                                                   `line_total`

  `Loyalty_Accounts`       Current points balance  `customer_id` (PK/FK),
                           per customer            `points_balance`

  `Loyalty_Transactions`   Immutable-style point   `loyalty_txn_id` (PK),
                           activity ledger         `customer_id` (FK),
                                                   `sale_id` (nullable
                                                   FK), `reward_id`
                                                   (nullable FK),
                                                   `txn_type`, `points`,
                                                   `txn_date`,
                                                   `description`

  `Rewards`                Redeemable rewards      `reward_id` (PK),
                                                   `reward_name`,
                                                   `points_required`,
                                                   `is_active`

  `Redemptions`            Successful reward       `redemption_id` (PK),
                           redemption record       `customer_id` (FK),
                                                   `reward_id` (FK),
                                                   `points_used`,
                                                   `redemption_date`
  ------------------------------------------------------------------------

### Main relationships

-   One customer can make many sales.
-   One sale can contain many sale items.
-   One product can appear in many sale items.
-   Each customer has one loyalty account.
-   One customer can have many loyalty transactions.
-   One reward can be redeemed many times.
-   A redemption belongs to one customer and one reward.
-   A sale may generate a loyalty transaction.

Use appropriate foreign keys and indexes. Decide and document whether a
sale must always belong to a registered customer or whether
walk-in/guest sales are allowed. For this project's simplest version,
require a registered customer.

## 5. Important Business Rules

The implementation must document and consistently enforce these rules:

1.  Customer IDs, product IDs, sale IDs, reward IDs, and transaction IDs
    must be unique.
2.  A sale must reference an existing customer.
3.  A sale item must reference an existing sale and product.
4.  Quantity must be a positive integer; unit price and reward point
    cost must not be negative.
5.  A sale must not reduce stock below zero.
6.  Sale totals must be calculated from their sale items; do not rely on
    users to enter arbitrary totals.
7.  Loyalty points must be awarded only once for a completed eligible
    sale.
8.  A customer cannot redeem more points than their available balance.
9.  Failed sales or redemptions must not leave partial changes. Use
    transactions and rollback where appropriate.
10. Every points earning or redemption event must be recorded in
    `Loyalty_Transactions`.
11. Historical sales and loyalty transactions should be retained. Avoid
    deleting records that are needed for history.
12. The team must choose one simple points conversion rule and state it
    in the SQL documentation. Suggested example: **1 point for every
    ₹100 of eligible sale value**, using whole-number points. This is a
    proposed project rule, not a claim about a real supermarket policy.

## 6. SQL Features to Demonstrate

Use the features that are part of the course syllabus and relevant to
this design.

  -----------------------------------------------------------------------
  DBMS feature                        Planned use
  ----------------------------------- -----------------------------------
  DDL (`CREATE`, `ALTER`, `DROP`)     Create and maintain database
                                      objects

  DML (`INSERT`, `UPDATE`, `DELETE`)  Add and maintain records

  Constraints                         Protect data integrity

  Joins                               Combine customers, sales, products,
                                      and loyalty data

  Aggregate functions and `GROUP BY`  Sales totals, popular products,
                                      customer totals

  Subqueries                          Filtering and analytical queries

  Views                               Reusable reports

  Stored procedures                   Complete sale, earn points, redeem
                                      reward

  Stored functions                    Reusable calculations, such as
                                      points calculation

  Triggers                            Validate or automate carefully
                                      selected database actions

  Transactions                        Keep sale and redemption operations
                                      atomic

  Cursors/loops/handlers              Include only if required by the
                                      syllabus or a meaningful report
                                      task
  -----------------------------------------------------------------------

Do not add a trigger merely to demonstrate a trigger. Avoid duplicate
business logic between triggers and procedures. Document which SQL
object is responsible for each rule.

## 7. Team Work Distribution

Each member owns a clearly defined module, including its tables, SQL
logic, sample data, and tests. All three members must review the
integrated schema and test the complete workflow together.

### Member 1 --- ARMAAN KHAN: Customer and Loyalty Account Module

**Ownership** - `Customers` - `Loyalty_Accounts`

**Tasks** 1. Design and create the customer and loyalty-account tables.
2. Add primary keys, unique phone/email rules where appropriate, and
validation constraints. 3. Prepare realistic sample customer records. 4.
Implement customer-related insert/update/search SQL. 5. Implement the
logic to create a loyalty account for a new customer. 6. Implement
customer-level loyalty balance retrieval. 7. Create or contribute a view
for customer profile and current points. 8. Write test cases for
duplicate customer details, missing values, and account creation.

**Deliverables** - `01_customers_loyalty_schema.sql` -
`01_customers_loyalty_data.sql` - `01_customers_loyalty_tests.sql`

### Member 2 --- SHREYA SHARMA: Products, Sales, and Purchase History Module

**Ownership** - `Products` - `Sales` - `Sale_Items`

**Tasks** 1. Design and create product, sales, and sale-item tables. 2.
Define foreign keys and quantity/price constraints. 3. Insert sample
products and categories. 4. Implement the sale-recording procedure or
agreed SQL workflow. 5. Calculate line totals and sale totals from
quantities and unit prices. 6. Ensure stock is checked and updated
safely when a sale is completed. 7. Create purchase-history
queries/views for a customer. 8. Test insufficient stock, invalid
quantity, incorrect product/customer IDs, and multi-item sales.

**Deliverables** - `02_products_sales_schema.sql` -
`02_products_sales_data.sql` - `02_products_sales_logic.sql` -
`02_products_sales_tests.sql`

### Member 3 --- TUSHAR: Rewards, Point Transactions, Reports, and Integration

**Ownership** - `Rewards` - `Redemptions` - `Loyalty_Transactions` -
Integration-level reports and test plan

**Tasks** 1. Design and create rewards, redemption, and
loyalty-transaction tables. 2. Define the point conversion rule with the
team and document it. 3. Implement point earning for a completed
eligible sale, coordinating with Member 2's sale workflow. 4. Implement
reward redemption with balance validation and transaction safety. 5.
Record every points credit/debit in the loyalty transaction ledger. 6.
Create views/reports for sales and loyalty activity, such as points
earned/redeemed and reward history. 7. Integrate all members' SQL
scripts in the correct execution order. 8. Run end-to-end tests and
maintain the final test/results section.

**Deliverables** - `03_rewards_loyalty_transactions_schema.sql` -
`03_rewards_loyalty_logic.sql` - `04_reports_views.sql` -
`05_integration_tests.sql`

### Shared responsibilities

-   Agree on table and column names before coding.
-   Review one another's SQL and test each other's module.
-   Resolve integration issues together.
-   Ensure all scripts run from a clean database in the documented
    order.
-   Each member must understand the complete project for the viva;
    module ownership does not limit viva preparation.

## 8. Suggested Repository Structure

``` text
supermarket-loyalty-system/
│
├── README.md
├── antigravity.md
├── brief.md
│
├── sql/
│   ├── 00_create_database.sql
│   ├── 01_customers_loyalty_schema.sql
│   ├── 02_products_sales_schema.sql
│   ├── 03_rewards_loyalty_transactions_schema.sql
│   ├── 04_constraints_indexes.sql
│   ├── 05_sample_data.sql
│   ├── 06_procedures_functions.sql
│   ├── 07_triggers.sql
│   ├── 08_views_reports.sql
│   └── 09_test_queries.sql
│
└── docs/
    ├── database_design.md
    └── test_cases.md
```

The team may keep member-owned files separate during development, then
combine them into the ordered final scripts. Avoid maintaining two
competing versions of the same table or procedure.

## 9. Recommended Build Order

1.  Agree on MySQL version, naming conventions, point conversion, and
    business rules.
2.  Finalize the ER diagram and table relationships.
3.  Create the database and base tables.
4.  Add constraints and indexes.
5.  Insert sample data.
6.  Implement sales and stock handling.
7.  Implement loyalty earning and redemption.
8.  Add views and report queries.
9.  Test normal, boundary, and failure cases.
10. Run every script from a clean database and prepare the demo/viva.

## 10. Minimum Demonstration Scenario

The final project should be able to demonstrate this complete flow:

1.  Add a customer and create their loyalty account.
2.  Add products with prices and stock quantities.
3.  Add one or more rewards with point costs.
4.  Record a sale containing multiple products.
5.  Verify the sale total and reduced product stock.
6.  Verify that eligible loyalty points were credited exactly once.
7.  Display the customer's purchase history and point balance.
8.  Redeem a reward when the customer has sufficient points.
9.  Verify that the points balance was reduced and the redemption was
    recorded.
10. Attempt an invalid redemption or an out-of-stock sale and verify
    that no partial changes remain.

## 11. Testing Checklist

-   [ ] Database and all tables create successfully.
-   [ ] Primary and foreign key constraints work.
-   [ ] Duplicate customer unique fields are rejected.
-   [ ] Invalid prices, quantities, and point values are rejected.
-   [ ] A valid sale with multiple items succeeds.
-   [ ] Sale total is correct.
-   [ ] Stock decreases by the sold quantity.
-   [ ] Insufficient stock prevents the sale.
-   [ ] Points are credited according to the documented rule.
-   [ ] The same sale cannot earn points twice.
-   [ ] Sufficient-balance redemption succeeds.
-   [ ] Insufficient-balance redemption fails safely.
-   [ ] Loyalty ledger and current balance agree.
-   [ ] Purchase history and report views return correct results.
-   [ ] All scripts run in order on a fresh database.

## 12. Final Deliverables

-   SQL scripts to create the database, tables, constraints, and
    indexes.
-   Sample data for a meaningful demonstration.
-   Stored procedures/functions/triggers/views required by the chosen
    design and syllabus.
-   Test queries and expected outcomes.
-   ER diagram and concise database design notes.
-   This README, the Antigravity instructions, and the project brief.

**Project principle:** Keep the implementation minimal, relational,
testable, and entirely SQL-based. The database itself is the product.
