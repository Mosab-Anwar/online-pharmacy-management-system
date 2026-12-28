Online Pharmacy Management System
An academic Database Management Systems 2 (DBMS2) team project that models the core operations of an online pharmacy using Oracle Database, SQL, and PL/SQL.

The project focuses on translating pharmacy business requirements into a relational database design and database-level workflows for inventory, orders, prescription review, payment and delivery status tracking, and returns.
Project scope: This is an academic database implementation. It does not include a production web/mobile application, a real payment gateway, or a live courier integration. Payment and delivery activities are represented through records and statuses in the database.

Project Overview
An online pharmacy needs to manage more than medicine names and quantities. It must track stock by batch, monitor expiry dates, validate prescriptions, maintain order status, record payment and delivery information, and process returns consistently.

This project models these operations in an Oracle relational database and uses SQL and PL/SQL to enforce data integrity and implement the main business rules.
Key Features
1. Medicine and Inventory Management
- Store medicine details, categories, manufacturers, and prescription requirements.
- Track stock quantities separately for each medicine batch.
- Monitor production and expiry dates.
- Allocate stock from the batch with the earliest expiry date first (FEFO-style allocation).
- Prevent expired batches from being used for orders.
- Maintain reorder levels for inventory monitoring.
2. Customer and Address Management
- Store customer information and account records.
- Allow customers to maintain multiple delivery addresses.
- Validate that an order uses an address belonging to the same customer.
3. Order Management
- Create orders and add medicine line items.
- Calculate line totals and order totals.
- Track order status changes.
- Preserve the unit price recorded at the time of sale, even if the medicine's current price changes later.
4. Prescription Management
- Record prescription details associated with orders.
- Support pending, approved, and rejected prescription reviews.
- Hold orders that require a prescription until the review is completed.
- Prevent an order from progressing when its required prescription has not been approved.
5. Payment and Delivery Tracking
- Record payment attempts and their statuses, including pending, paid, failed, and refunded.
- Support database records for cash on delivery, card, and wallet payment methods.
- Keep failed payment attempts in the order's payment history.
- Record delivery and tracking details and maintain delivery statuses.
- Mark cash-on-delivery payments as paid when delivery is recorded as completed.
Note: These are database-level workflows and records. They do not represent integration with an external payment provider or courier service.
6. Returns and Refunds
- Submit and review return requests.
- Validate returned quantities against order details.
- Record return decisions and refund amounts.
- Restock only returned units marked as eligible for restocking.
Order Workflow
The database models the following high-level order lifecycle:
1. A customer creates an order and adds medicine items.
2. Stock is allocated from the batch with the earliest expiry date.
3. If an item requires a prescription, the order waits for prescription review.
4. An approved prescription allows the order to proceed; a rejected prescription results in cancellation and stock release.
5. The order is prepared after payment, or follows the cash-on-delivery flow.
6. Delivery status is recorded until the order is delivered.
7. A customer may request a return. If approved, the refund is recorded and eligible units are returned to stock.
Order statuses
PENDING · PRESCRIPTION_REVIEW · CONFIRMED · PREPARING · SHIPPED · DELIVERED · CANCELLED · RETURNED
Database Design
The database contains 11 core tables grouped around the system's main entities:
Area	Tables
Customers and addresses	CUSTOMERS, ADDRESSES
Medicines and inventory	MEDICINES, MEDICINE_BATCHES
Orders	ORDERS, ORDER_DETAILS, ORDER_STATUS_LOG
Prescription review	PRESCRIPTIONS
Payments and deliveries	PAYMENTS, DELIVERIES
Returns	RETURNS
The design includes:
- An Entity Relationship Diagram (ERD) and relational schema.
- Primary keys and foreign keys.
- NOT NULL, UNIQUE, and CHECK constraints.
- One-to-many and optional relationships.
- Composite foreign keys for cross-entity consistency.
- Database views, sequences, indexes, and triggers.
Important design decisions
- Stock per batch: Quantity and expiry date are stored in MEDICINE_BATCHES, because separate batches of the same medicine can have different expiry dates.
- Earliest-expiry allocation: Order stock is taken from the batch that expires first.
- Address ownership: A composite foreign key ensures an order cannot use an address belonging to a different customer.
- Batch ownership: A composite foreign key ensures an order line references a batch that belongs to the selected medicine.
- Price history: The unit price is stored in ORDER_DETAILS at the time of sale, preserving historical order values.
- Payment history: Failed payment attempts remain recorded; another attempt is stored separately.
- One delivery per order: A unique constraint enforces the one-delivery-per-order relationship.
- Prescription validation: Database logic prevents an order requiring a prescription from progressing before approval.
- Order history: Status changes are recorded in ORDER_STATUS_LOG.
The schema follows normalization principles, with documented exceptions for stored totals and repeated key columns used to enforce composite relationships. These cases are controlled through constraints and triggers.
SQL and PL/SQL Implementation
The project uses Oracle SQL and PL/SQL to implement database structure, validation, and business operations.
SQL
- Table creation and relational schema implementation.
- SELECT, INSERT, UPDATE, and DELETE operations.
- Joins, grouping, and aggregate queries.
- Primary keys, foreign keys, and integrity constraints.
- Views, sequences, and indexes.
PL/SQL
- Stored procedures and functions.
- Cursors.
- Triggers for validation and database-side rules.
- A central package, PKG_PHARMACY_MGMT, for pharmacy management operations.
- Exception handling.
- Transaction control using COMMIT, ROLLBACK, and SAVEPOINT.
The documented database object inventory includes 2 views, 7 sequences, 5 triggers, 2 functions, 1 standalone procedure, and 1 package.
Transaction and Concurrency Control
The project applies transaction management to keep multi-step operations consistent. For example, when an order contains multiple items, a failure during processing should not leave the order partially saved.

It also models concurrent access to medicine stock using:
- SELECT FOR UPDATE.
- Row-level locking.
- Conditional stock updates.
These mechanisms address the scenario in which multiple sessions attempt to purchase the same remaining stock and help prevent overselling or negative inventory.
Backup and Recovery
The project includes a simple file-level backup and recovery implementation for the project files. This component should not be confused with Oracle Data Pump or a verified Oracle database schema export/import process.
Testing
The project includes test scenarios covering areas such as:
- Primary-key, foreign-key, NOT NULL, UNIQUE, and CHECK constraints.
- Invalid medicine quantities and insufficient stock.
- Expired medicine batches.
- Prescription validation.
- Order, payment, and delivery workflows.
- Return quantity validation and inventory restoration.
- Transaction rollback and concurrent database access.
The presence of a documented test scenario does not by itself mean that the test passed. Test outcomes should only be reported as verified when supported by actual execution output.
Technology Stack and Development Environment
- Database: Oracle Database
- Languages: SQL and PL/SQL
- Development environment: Visual Studio Code on Ubuntu
- Database tooling: Oracle SQL Developer extension for VS Code
Getting Started
You will need:
- Access to an Oracle Database instance.
- An Oracle-compatible SQL client, such as Oracle SQL Developer or the Oracle SQL Developer extension for VS Code.
To set up the project:
1. Clone this repository.
2. Connect your SQL client to the Oracle Database schema you will use for the project.
3. Review the SQL scripts and execute them in dependency order, starting with the tables and foundational database objects.
4. Create the constraints, sequences, views, and indexes required by the schema.
5. Run the PL/SQL package specification and body, followed by the related procedures, functions, and triggers in the order required by their dependencies.
6. Load the project's sample data, if included.
7. Run the relevant test scripts and review the actual Oracle execution output.
The exact script names and execution order should be documented here to match the files included in the repository before publication.
 
 ## Team & Contributions

This project was developed by a team of five Computer Science
students as the practical project for DBMS2.

The work was divided across database design, SQL implementation,
PL/SQL programming, order management, transaction management,
concurrency control, and backup and recovery.

### My Contribution 

My main responsibilities included:

- Working on the project's file-level Backup & Recovery implementation.
- Contributing to the Returns & Refunds workflow.
- Supporting project integration and testing.
- Preparing the project documentation and overall technical outline.

This was a collaborative project, and the implementation
represents the combined work of all five team members.
