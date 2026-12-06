# Antigravity Project Instructions

## Read these files first

Before making **any** code or file change, read all three project
documents:

1.  `README.md` --- full scope, schema proposal, business rules, team
    ownership, deliverables, and test checklist.
2.  `brief.md` --- concise project definition and non-negotiable
    boundaries.
3.  `antigravity.md` --- these implementation and collaboration
    instructions.

If any requirement is unclear or two documents conflict, stop and ask
the user instead of silently choosing a different project direction. The
README and brief define the intended project; this file defines how you
must work.

## Project identity

**LoyaltyMart** (Supermarket Loyalty Point & Purchase System)

This is a DBMS academic project for a three-member team. It manages
customers, products, sales, purchase history, loyalty points
earned/redeemed, rewards, and reward transactions.

## Non-negotiable requirement: DBMS only

-   Implement the project using SQL in MySQL 8.0+ unless the user
    specifies another course-approved DBMS.
-   The database and SQL objects are the complete application for this
    project.
-   Do not create a frontend, website, dashboard, GUI, backend service,
    REST API, mobile app, Python/Java/JavaScript application, Node
    project, or external API integration.
-   Do not introduce frameworks, package managers, build tools,
    containers, or deployment infrastructure.
-   Use `.sql` files for database implementation and `.md` files for
    project documentation.
-   Do not add unnecessary features beyond the agreed project scope.

## Required functionality

The database must support:

1.  Customer records and customer lookup.
2.  Product catalogue, prices, and stock quantities.
3.  Sales with one or more line items.
4.  Customer purchase history.
5.  Loyalty points earned from eligible sales.
6.  Reward catalogue and point redemption.
7.  A transaction ledger recording points earned and redeemed.
8.  SQL reports for sales, customers, stock, purchase history, and
    loyalty activity.

Follow the detailed business rules and proposed relationships in
`README.md`. The points conversion rule must be explicitly agreed by the
team and documented. The suggested starting rule is 1 point per ₹100 of
eligible sale value; do not quietly change it.

## Database design rules

-   Use clear, consistent names and a relational design.
-   Define primary keys and foreign keys for all relevant relationships.
-   Apply suitable `NOT NULL`, `UNIQUE`, `CHECK`, and default
    constraints where supported by the selected MySQL version.
-   Use appropriate data types: for example, `DECIMAL` for money,
    integer types for quantities/points, and suitable `DATE`/`DATETIME`
    columns.
-   Do not use floating-point types for currency.
-   Prevent negative stock, invalid quantities, negative prices, and
    negative reward costs.
-   Keep historical sales and loyalty transactions available for
    audit/history.
-   Avoid redundant columns and duplicated sources of truth.
-   Use indexes on foreign keys and columns commonly used for lookups
    when justified.
-   Document any design decision that differs from the README proposal.

## SQL implementation rules

-   Use procedures for meaningful multi-step operations such as
    completing a sale or redeeming a reward.
-   Use functions only for reusable calculations where appropriate.
-   Use triggers selectively. Do not create triggers that duplicate
    procedure logic or cause hidden side effects.
-   Use transactions for operations that update multiple related tables.
    On failure, roll back all related changes.
-   Ensure a sale cannot oversell stock.
-   Ensure a sale cannot award points more than once.
-   Ensure redemption cannot make a loyalty balance negative.
-   Record point credits and debits in the loyalty transaction ledger.
-   Use views for reusable reporting queries.
-   Use cursors, loops, and handlers only when required by the syllabus
    or when they solve a genuine task.
-   Include `DROP ... IF EXISTS` where appropriate so scripts can be
    rerun during development, while avoiding destructive actions against
    user data without explicit permission.
-   Be explicit about MySQL syntax and delimiter changes for stored
    programs.
-   Do not assume syntax from PostgreSQL, SQL Server, Oracle, or SQLite
    works in MySQL.

## Team ownership

Respect the ownership in `README.md`:

-   **Armaan Khan:** `Customers`, `Loyalty_Accounts`, customer
    operations and tests.
-   **Shreya Sharma:** `Products`, `Sales`, `Sale_Items`, sale workflow,
    stock handling and tests.
-   **Tushar:** `Rewards`, `Redemptions`, `Loyalty_Transactions`, point
    earning/redemption integration, reports, and end-to-end tests.

Do not reassign modules or overwrite a teammate's work without the
user's instruction. Coordinate shared table/column names and procedure
interfaces before integrating modules.

## Repository and file organization

Prefer the SQL folder structure in `README.md`. Keep scripts logically
separated and numbered so they execute in dependency order. Avoid
creating duplicate schema definitions in multiple files.

Suggested execution order:

1.  Create database.
2.  Create base tables.
3.  Add constraints/indexes.
4.  Insert sample data.
5.  Create procedures/functions.
6.  Create triggers.
7.  Create views/reports.
8.  Run test queries.

If a different order is required by dependencies, explain it and update
the documentation.

## Workflow before every change

1.  Read the relevant sections of `README.md`, `brief.md`, and this
    file.
2.  Inspect the current repository and existing SQL before editing.
3.  Identify the exact requirement and files affected.
4.  Preserve working code and teammate contributions.
5.  Make the smallest change that satisfies the requirement.
6.  Check table names, column names, keys, types, and routine interfaces
    against the shared schema.
7.  Run the relevant SQL checks if a MySQL environment is available.
    Never claim a script was executed if it was only inspected.
8.  Report changed files, what changed, tests actually run, and any
    remaining issue.

Do not regenerate the entire project when asked to fix one query or
module. Do not delete or replace existing work merely to make the folder
match the suggested structure.

## Quality and testing expectations

For every major operation, include: - A valid success case. - An invalid
input case. - A boundary case. - Verification queries showing the
resulting database state.

At minimum, test: - Customer creation and uniqueness. - Product creation
and valid stock. - Multi-item sale and total calculation. - Stock
deduction and insufficient-stock rollback. - Points earning and
duplicate-award prevention. - Successful redemption and
insufficient-balance rejection. - Loyalty ledger consistency. -
Purchase-history and reporting views.

Use sample data that is clearly fictional. Do not use real customer
personal data.

## Interaction rules

-   Ask before making a major schema change, changing the points policy,
    changing the DBMS, adding a non-SQL technology, or removing existing
    project files.
-   If a required detail is missing, ask one focused question rather
    than inventing a business rule.
-   Keep explanations beginner-friendly and explain important SQL
    decisions so the three students can defend the work in a DBMS viva.
-   Prioritize correctness, referential integrity, transaction safety,
    and simplicity over cleverness or excessive features.
