# Project Brief --- LoyaltyMart

## Overview

**LoyaltyMart** is a three-member, SQL-only DBMS project (Supermarket
Loyalty Point & Purchase System) that manages supermarket customers,
products, sales, purchase history, loyalty points, rewards, and point
redemption.

## Problem

A supermarket needs a structured way to maintain customer and product
records, record purchases, track stock, reward customers for eligible
purchases, and ensure that redeemed points are deducted and recorded
correctly.

## Objective

Design and implement a relational database that stores this information
consistently and demonstrates core DBMS concepts through SQL.

## Core modules

1.  **Customers:** customer profiles and loyalty account creation.
2.  **Products:** product catalogue, prices, and stock.
3.  **Sales:** receipts, sale items, totals, and customer purchase
    history.
4.  **Loyalty:** points earned, current balance, and transaction
    history.
5.  **Rewards:** reward catalogue and redemption records.
6.  **Reports:** sales summaries, purchase history, stock status, and
    loyalty reports.

## Proposed main tables

`Customers`, `Products`, `Sales`, `Sale_Items`, `Loyalty_Accounts`,
`Loyalty_Transactions`, `Rewards`, and `Redemptions`.

## Key rules

-   Use primary and foreign keys to maintain relationships.
-   Use `DECIMAL` for monetary values.
-   A sale must contain valid products and positive quantities.
-   Stock must not become negative.
-   Sale totals must be calculated from sale items.
-   Award points only once for an eligible completed sale.
-   A customer cannot redeem more points than their balance.
-   Record every point credit and debit in the loyalty transaction
    ledger.
-   Use transactions so failed sales/redemptions do not leave partial
    updates.
-   Agree on and document one points conversion rule. Suggested example:
    1 point per ₹100 of eligible sale value.

## Technology and scope

-   **Database:** MySQL 8.0+ (confirm the course environment before
    relying on version-specific features).
-   **Implementation:** SQL only.
-   **No application layer:** no frontend, website, GUI, backend, API,
    Python, Java, JavaScript, or external service.
-   Use SQL tables, constraints, joins, aggregate queries, procedures,
    functions, triggers, transactions, and views where relevant to the
    syllabus.

## Team division

  -----------------------------------------------------------------------
  Team member                         Module ownership
  ----------------------------------- -----------------------------------
  **Armaan Khan**                     Customers, loyalty accounts,
                                      customer operations, customer tests

  **Shreya Sharma**                   Products, sales, sale items, stock
                                      handling, purchase history, module
                                      tests

  **Tushar**                          Rewards, redemptions, loyalty
                                      transaction ledger, point
                                      earning/redemption integration,
                                      reports, end-to-end tests
  -----------------------------------------------------------------------

All members share responsibility for schema agreement, integration, peer
review, and viva preparation.

## Expected deliverables

-   Database creation and schema SQL.
-   Constraints and indexes.
-   Fictional sample data.
-   Procedures/functions/triggers as appropriate.
-   Views and report queries.
-   Test cases and verification queries.
-   ER diagram and documentation (`README.md`, `antigravity.md`,
    `brief.md`).

## Definition of done

A clean database setup must allow the team to add a customer, add
products and rewards, record a multi-item sale, verify totals and stock
changes, credit loyalty points, display purchase history, redeem a
reward, and verify the updated balance and transaction history. Invalid
stock or insufficient points must fail safely without partial changes.

**Guiding principle:** Keep it minimal, relational, SQL-based, and easy
for all three team members to explain.
