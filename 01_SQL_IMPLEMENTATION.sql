-- Online Pharmacy Management System
-- 01: Tables, constraints, views and sample data
-- Run with F5 in an empty schema.


SET DEFINE OFF
SET SERVEROUTPUT ON

/*
0. Reset - only to reinstall the project. It deletes the tables below and their data.
   Select from BEGIN to END; and press F5.

BEGIN
    FOR o IN (
        SELECT object_type, object_name
          FROM user_objects
         WHERE object_type IN ('TABLE', 'VIEW', 'SEQUENCE', 'PROCEDURE', 'FUNCTION', 'PACKAGE')
           AND object_name IN (
               'CUSTOMERS', 'ADDRESSES', 'MEDICINES', 'MEDICINE_BATCHES', 'ORDERS',
               'ORDER_DETAILS', 'PRESCRIPTIONS', 'PAYMENTS', 'DELIVERIES', 'RETURNS',
               'ORDER_STATUS_LOG', 'V_VALID_MEDICINE_STOCK', 'V_ORDER_SUMMARY',
               'SEQ_ORDERS', 'SEQ_ORDER_DETAILS', 'SEQ_PRESCRIPTIONS', 'SEQ_PAYMENTS',
               'SEQ_DELIVERIES', 'SEQ_RETURNS', 'SEQ_ORDER_STATUS_LOG',
               'PKG_PHARMACY_MGMT', 'FN_GET_AVAILABLE_STOCK', 'FN_PRESCRIPTION_MISSING',
               'SP_PRINT_INVENTORY_ALERTS',
               'INVENTORY_INIT_CONTROL', 'FN_CALC_ORDER_PROFIT', 'FN_CUSTOMER_TOTAL_SPENT',
               'SP_PLACE_ORDER', 'SP_REVIEW_PRESCRIPTION', 'SP_PROCESS_RETURN',
               'SP_M4_PLACE_ORDER_TX', 'SP_M4_UPDATE_PAYMENT', 'SP_M4_CREATE_DELIVERY',
               'SP_M4_UPDATE_DELIVERY_STATUS')
    ) LOOP
        EXECUTE IMMEDIATE 'DROP ' || o.object_type || ' ' || o.object_name ||
            CASE WHEN o.object_type = 'TABLE' THEN ' CASCADE CONSTRAINTS PURGE' END;
    END LOOP;
END;
*/


-- 1. Tables (parent tables are created before child tables)

CREATE TABLE customers (
    customer_id   NUMBER(10)    CONSTRAINT pk_customers PRIMARY KEY,
    first_name    VARCHAR2(50)  NOT NULL,
    last_name     VARCHAR2(50)  NOT NULL,
    email         VARCHAR2(100) NOT NULL CONSTRAINT uq_customers_email UNIQUE,
    phone         VARCHAR2(20)  NOT NULL CONSTRAINT uq_customers_phone UNIQUE,
    date_of_birth DATE,
    created_at    DATE          DEFAULT SYSDATE NOT NULL
);

-- UNIQUE (address_id, customer_id) lets ORDERS check that the address belongs to the customer.
CREATE TABLE addresses (
    address_id  NUMBER(10)    CONSTRAINT pk_addresses PRIMARY KEY,
    customer_id NUMBER(10)    NOT NULL CONSTRAINT fk_address_customer REFERENCES customers(customer_id),
    street      VARCHAR2(150) NOT NULL,
    city        VARCHAR2(60)  NOT NULL,
    governorate VARCHAR2(60)  NOT NULL,
    postal_code VARCHAR2(10),
    is_default  CHAR(1)       DEFAULT 'N' NOT NULL
        CONSTRAINT ck_address_default CHECK (is_default IN ('Y', 'N')),
    CONSTRAINT uq_address_owner UNIQUE (address_id, customer_id)
);

CREATE TABLE medicines (
    medicine_id           NUMBER(10)    CONSTRAINT pk_medicines PRIMARY KEY,
    medicine_name         VARCHAR2(100) NOT NULL,
    generic_name          VARCHAR2(100),
    category              VARCHAR2(50)  NOT NULL,
    manufacturer          VARCHAR2(100),
    unit_price            NUMBER(10,2)  NOT NULL
        CONSTRAINT ck_medicine_price CHECK (unit_price > 0),
    requires_prescription CHAR(1)       DEFAULT 'N' NOT NULL
        CONSTRAINT ck_medicine_rx CHECK (requires_prescription IN ('Y', 'N')),
    reorder_level         NUMBER(6)     DEFAULT 10 NOT NULL
        CONSTRAINT ck_medicine_reorder CHECK (reorder_level >= 0),
    is_active             CHAR(1)       DEFAULT 'Y' NOT NULL
        CONSTRAINT ck_medicine_active CHECK (is_active IN ('Y', 'N'))
);

-- Stock is stored per batch because every batch has its own expiry date.
CREATE TABLE medicine_batches (
    batch_id          NUMBER(10)   CONSTRAINT pk_medicine_batches PRIMARY KEY,
    medicine_id       NUMBER(10)   NOT NULL CONSTRAINT fk_batch_medicine REFERENCES medicines(medicine_id),
    batch_number      VARCHAR2(30) NOT NULL,
    quantity_in_stock NUMBER(8)    DEFAULT 0 NOT NULL
        CONSTRAINT ck_batch_quantity CHECK (quantity_in_stock >= 0),
    production_date   DATE,
    expiry_date       DATE         NOT NULL,
    purchase_price    NUMBER(10,2) CONSTRAINT ck_batch_price CHECK (purchase_price >= 0),
    CONSTRAINT uq_batch_number   UNIQUE (medicine_id, batch_number),
    CONSTRAINT uq_batch_medicine UNIQUE (batch_id, medicine_id),
    CONSTRAINT ck_batch_dates    CHECK (expiry_date > production_date)
);

CREATE TABLE orders (
    order_id     NUMBER(10)   CONSTRAINT pk_orders PRIMARY KEY,
    customer_id  NUMBER(10)   NOT NULL CONSTRAINT fk_order_customer REFERENCES customers(customer_id),
    address_id   NUMBER(10)   NOT NULL,
    order_date   DATE         DEFAULT SYSDATE NOT NULL,
    order_status VARCHAR2(20) DEFAULT 'PENDING' NOT NULL
        CONSTRAINT ck_order_status CHECK (order_status IN
            ('PENDING', 'PRESCRIPTION_REVIEW', 'CONFIRMED', 'PREPARING',
             'SHIPPED', 'DELIVERED', 'CANCELLED', 'RETURNED')),
    total_amount NUMBER(10,2) DEFAULT 0 NOT NULL
        CONSTRAINT ck_order_total CHECK (total_amount >= 0),
    CONSTRAINT fk_order_address FOREIGN KEY (address_id, customer_id)
        REFERENCES addresses(address_id, customer_id)
);

-- Junction table: resolves the M:N relationship between ORDERS and MEDICINES.
CREATE TABLE order_details (
    order_detail_id NUMBER(10)   CONSTRAINT pk_order_details PRIMARY KEY,
    order_id        NUMBER(10)   NOT NULL CONSTRAINT fk_line_order REFERENCES orders(order_id),
    medicine_id     NUMBER(10)   NOT NULL CONSTRAINT fk_line_medicine REFERENCES medicines(medicine_id),
    batch_id        NUMBER(10)   NOT NULL,
    quantity        NUMBER(6)    NOT NULL CONSTRAINT ck_line_quantity CHECK (quantity > 0),
    unit_price      NUMBER(10,2) NOT NULL CONSTRAINT ck_line_price CHECK (unit_price > 0),
    line_total      NUMBER(10,2) NOT NULL,
    CONSTRAINT ck_line_total CHECK (line_total = quantity * unit_price),
    CONSTRAINT uq_line_order UNIQUE (order_detail_id, order_id),
    CONSTRAINT fk_line_batch FOREIGN KEY (batch_id, medicine_id)
        REFERENCES medicine_batches(batch_id, medicine_id)
);

CREATE TABLE prescriptions (
    prescription_id NUMBER(10)    CONSTRAINT pk_prescriptions PRIMARY KEY,
    order_id        NUMBER(10)    NOT NULL CONSTRAINT fk_prescription_order REFERENCES orders(order_id),
    doctor_name     VARCHAR2(100) NOT NULL,
    issue_date      DATE          NOT NULL,
    image_path      VARCHAR2(255),
    review_status   VARCHAR2(20)  DEFAULT 'PENDING' NOT NULL
        CONSTRAINT ck_review_status CHECK (review_status IN ('PENDING', 'APPROVED', 'REJECTED')),
    reviewed_by     VARCHAR2(100),
    review_date     DATE,
    review_notes    VARCHAR2(255),
    CONSTRAINT ck_review_fields CHECK (
        (review_status = 'PENDING' AND reviewed_by IS NULL AND review_date IS NULL)
        OR (review_status <> 'PENDING' AND reviewed_by IS NOT NULL AND review_date IS NOT NULL))
);

-- An order may have several payment attempts (for example FAILED, then PAID).
CREATE TABLE payments (
    payment_id      NUMBER(10)   CONSTRAINT pk_payments PRIMARY KEY,
    order_id        NUMBER(10)   NOT NULL CONSTRAINT fk_payment_order REFERENCES orders(order_id),
    payment_method  VARCHAR2(20) NOT NULL
        CONSTRAINT ck_payment_method CHECK (payment_method IN ('CASH_ON_DELIVERY', 'CREDIT_CARD', 'WALLET')),
    payment_status  VARCHAR2(20) DEFAULT 'PENDING' NOT NULL
        CONSTRAINT ck_payment_status CHECK (payment_status IN ('PENDING', 'PAID', 'FAILED', 'REFUNDED')),
    amount          NUMBER(10,2) NOT NULL CONSTRAINT ck_payment_amount CHECK (amount > 0),
    payment_date    DATE,
    transaction_ref VARCHAR2(50) CONSTRAINT uq_payment_ref UNIQUE
);

-- UNIQUE (order_id) makes the relationship ORDERS 1 : 0..1 DELIVERIES.
CREATE TABLE deliveries (
    delivery_id     NUMBER(10)   CONSTRAINT pk_deliveries PRIMARY KEY,
    order_id        NUMBER(10)   NOT NULL
        CONSTRAINT uq_delivery_order UNIQUE
        CONSTRAINT fk_delivery_order REFERENCES orders(order_id),
    courier_name    VARCHAR2(60),
    tracking_number VARCHAR2(40) CONSTRAINT uq_delivery_tracking UNIQUE,
    delivery_status VARCHAR2(20) DEFAULT 'PENDING' NOT NULL
        CONSTRAINT ck_delivery_status CHECK (delivery_status IN
            ('PENDING', 'OUT_FOR_DELIVERY', 'DELIVERED', 'FAILED')),
    shipped_date    DATE,
    delivered_date  DATE,
    CONSTRAINT ck_delivery_dates CHECK (
        delivered_date IS NULL OR (shipped_date IS NOT NULL AND delivered_date >= shipped_date))
);

CREATE TABLE returns (
    return_id         NUMBER(10)    CONSTRAINT pk_returns PRIMARY KEY,
    order_id          NUMBER(10)    NOT NULL CONSTRAINT fk_return_order REFERENCES orders(order_id),
    order_detail_id   NUMBER(10)    NOT NULL,
    return_date       DATE          DEFAULT SYSDATE NOT NULL,
    return_reason     VARCHAR2(255) NOT NULL,
    return_status     VARCHAR2(20)  DEFAULT 'REQUESTED' NOT NULL
        CONSTRAINT ck_return_status CHECK (return_status IN ('REQUESTED', 'APPROVED', 'REJECTED')),
    quantity_returned NUMBER(6)     NOT NULL
        CONSTRAINT ck_return_quantity CHECK (quantity_returned > 0),
    is_restockable    CHAR(1)       CONSTRAINT ck_return_restock CHECK (is_restockable IN ('Y', 'N')),
    refund_amount     NUMBER(10,2)  DEFAULT 0 NOT NULL
        CONSTRAINT ck_return_refund CHECK (refund_amount >= 0),
    CONSTRAINT ck_return_review CHECK (return_status <> 'APPROVED' OR is_restockable IS NOT NULL),
    CONSTRAINT fk_return_line FOREIGN KEY (order_detail_id, order_id)
        REFERENCES order_details(order_detail_id, order_id)
);

CREATE TABLE order_status_log (
    log_id     NUMBER(10)   CONSTRAINT pk_order_status_log PRIMARY KEY,
    order_id   NUMBER(10)   NOT NULL CONSTRAINT fk_log_order REFERENCES orders(order_id),
    old_status VARCHAR2(20) NOT NULL,
    new_status VARCHAR2(20) NOT NULL,
    changed_at DATE         DEFAULT SYSDATE NOT NULL,
    changed_by VARCHAR2(60)
);


-- 2. Sequences and indexes
-- Sample rows use small IDs, so the sequences start at 100.

CREATE SEQUENCE seq_orders           START WITH 100 NOCACHE;
CREATE SEQUENCE seq_order_details    START WITH 100 NOCACHE;
CREATE SEQUENCE seq_prescriptions    START WITH 100 NOCACHE;
CREATE SEQUENCE seq_payments         START WITH 100 NOCACHE;
CREATE SEQUENCE seq_deliveries       START WITH 100 NOCACHE;
CREATE SEQUENCE seq_returns          START WITH 100 NOCACHE;
CREATE SEQUENCE seq_order_status_log START WITH 100 NOCACHE;

CREATE INDEX idx_orders_customer         ON orders(customer_id);
CREATE INDEX idx_order_details_order     ON order_details(order_id);
CREATE INDEX idx_batches_medicine_expiry ON medicine_batches(medicine_id, expiry_date);


-- 3. Views

-- Sellable stock per active medicine (expired batches are not counted).
CREATE OR REPLACE VIEW v_valid_medicine_stock AS
SELECT medicine_id, medicine_name, category, unit_price, requires_prescription,
       reorder_level, valid_stock,
       CASE WHEN valid_stock <= reorder_level THEN 'LOW STOCK' ELSE 'AVAILABLE' END AS stock_status
  FROM (
        SELECT m.medicine_id, m.medicine_name, m.category, m.unit_price,
               m.requires_prescription, m.reorder_level,
               NVL(SUM(b.quantity_in_stock), 0) AS valid_stock
          FROM medicines m
          LEFT JOIN medicine_batches b
            ON b.medicine_id = m.medicine_id
           AND b.expiry_date > TRUNC(SYSDATE)
         WHERE m.is_active = 'Y'
         GROUP BY m.medicine_id, m.medicine_name, m.category, m.unit_price,
                  m.requires_prescription, m.reorder_level
       ) s;

-- One row per order, with its latest payment attempt and its delivery.
CREATE OR REPLACE VIEW v_order_summary AS
SELECT o.order_id,
       c.first_name || ' ' || c.last_name AS customer_name,
       a.city || ', ' || a.governorate    AS destination,
       o.order_date, o.order_status, o.total_amount,
       p.payment_method, p.payment_status,
       d.courier_name, d.delivery_status
  FROM orders o
  JOIN customers c ON c.customer_id = o.customer_id
  JOIN addresses a ON a.address_id  = o.address_id
  LEFT JOIN (
        SELECT order_id, payment_method, payment_status
          FROM payments
         WHERE payment_id IN (SELECT MAX(payment_id) FROM payments GROUP BY order_id)
       ) p ON p.order_id = o.order_id
  LEFT JOIN deliveries d ON d.order_id = o.order_id;


-- 4. Sample data (parent rows first)
-- Batch quantities are the CURRENT stock, after the three sample orders.

INSERT INTO customers (customer_id, first_name, last_name, email, phone, date_of_birth)
VALUES (1, 'Ahmed', 'Hassan', 'ahmed@mail.com', '01012345678', DATE '1990-03-14');
INSERT INTO customers (customer_id, first_name, last_name, email, phone, date_of_birth)
VALUES (2, 'Mona', 'Ibrahim', 'mona@mail.com', '01123456789', DATE '1985-07-22');
INSERT INTO customers (customer_id, first_name, last_name, email, phone, date_of_birth)
VALUES (3, 'Omar', 'Khaled', 'omar@mail.com', '01234567890', DATE '1998-11-05');
INSERT INTO customers (customer_id, first_name, last_name, email, phone, date_of_birth)
VALUES (4, 'Sara', 'Mahmoud', 'sara@mail.com', '01098765432', DATE '1993-01-30');

INSERT INTO addresses (address_id, customer_id, street, city, governorate, postal_code, is_default)
VALUES (1, 1, '15 Road 9, Maadi', 'Cairo', 'Cairo', '11431', 'Y');
INSERT INTO addresses (address_id, customer_id, street, city, governorate, postal_code, is_default)
VALUES (2, 2, '22 Corniche', 'Alexandria', 'Alexandria', '21500', 'Y');
INSERT INTO addresses (address_id, customer_id, street, city, governorate, postal_code, is_default)
VALUES (3, 3, '5 El Tahrir St', 'Mansoura', 'Dakahlia', '35511', 'Y');
INSERT INTO addresses (address_id, customer_id, street, city, governorate, postal_code, is_default)
VALUES (4, 4, '40 Abbas El Akkad', 'Cairo', 'Cairo', '11765', 'Y');

INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (1, 'Panadol 500mg', 'Paracetamol', 'Analgesic', 'GSK', 25, 'N', 20);
INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (2, 'Brufen 400mg', 'Ibuprofen', 'Analgesic', 'Abbott', 40, 'N', 15);
INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (3, 'Augmentin 1g', 'Amoxicillin + Clavulanic Acid', 'Antibiotic', 'GSK', 120, 'Y', 10);
INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (4, 'Concor 5mg', 'Bisoprolol', 'Cardiovascular', 'Merck', 60, 'Y', 10);
INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (5, 'Vitamin C 1000mg', 'Ascorbic Acid', 'Vitamins', 'Cid', 30, 'N', 25);
INSERT INTO medicines (medicine_id, medicine_name, generic_name, category, manufacturer, unit_price, requires_prescription, reorder_level)
VALUES (6, 'Ventolin Inhaler', 'Salbutamol', 'Respiratory', 'GSK', 70, 'Y', 8);

INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (1, 1, 'PAN-A', 198, TRUNC(SYSDATE) - 200, TRUNC(SYSDATE) + 500, 18);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (2, 1, 'PAN-B', 40, TRUNC(SYSDATE) - 700, TRUNC(SYSDATE) + 20, 17);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (3, 2, 'BRU-A', 8, TRUNC(SYSDATE) - 300, TRUNC(SYSDATE) + 300, 29);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (4, 3, 'AUG-A', 59, TRUNC(SYSDATE) - 150, TRUNC(SYSDATE) + 400, 90);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (5, 3, 'AUG-B', 5, TRUNC(SYSDATE) - 800, TRUNC(SYSDATE) - 15, 88);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (6, 4, 'CON-A', 10, TRUNC(SYSDATE) - 600, TRUNC(SYSDATE) + 25, 45);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (7, 5, 'VTC-A', 299, TRUNC(SYSDATE) - 250, TRUNC(SYSDATE) + 90, 20);
INSERT INTO medicine_batches (batch_id, medicine_id, batch_number, quantity_in_stock, production_date, expiry_date, purchase_price)
VALUES (8, 6, 'VEN-A', 6, TRUNC(SYSDATE) - 160, TRUNC(SYSDATE) + 200, 52);

-- Order 1: delivered.  Order 2: on the way.  Order 3: waiting for prescription review.
INSERT INTO orders (order_id, customer_id, address_id, order_date, order_status, total_amount)
VALUES (1, 1, 1, SYSDATE - 10, 'DELIVERED', 80);
INSERT INTO orders (order_id, customer_id, address_id, order_date, order_status, total_amount)
VALUES (2, 2, 2, SYSDATE - 5, 'SHIPPED', 120);
INSERT INTO orders (order_id, customer_id, address_id, order_date, order_status, total_amount)
VALUES (3, 3, 3, SYSDATE - 2, 'PRESCRIPTION_REVIEW', 120);

INSERT INTO order_details (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price, line_total)
VALUES (1, 1, 1, 1, 2, 25, 50);
INSERT INTO order_details (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price, line_total)
VALUES (2, 1, 5, 7, 1, 30, 30);
INSERT INTO order_details (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price, line_total)
VALUES (3, 2, 3, 4, 1, 120, 120);
INSERT INTO order_details (order_detail_id, order_id, medicine_id, batch_id, quantity, unit_price, line_total)
VALUES (4, 3, 4, 6, 2, 60, 120);

INSERT INTO prescriptions (prescription_id, order_id, doctor_name, issue_date, image_path, review_status, reviewed_by, review_date)
VALUES (1, 2, 'Dr. Tarek Fawzy', SYSDATE - 6, '/rx/1.jpg', 'APPROVED', 'Ph. Hala', SYSDATE - 5);
INSERT INTO prescriptions (prescription_id, order_id, doctor_name, issue_date, image_path)
VALUES (2, 3, 'Dr. Mervat Salah', SYSDATE - 3, '/rx/2.jpg');

INSERT INTO payments (payment_id, order_id, payment_method, payment_status, amount, payment_date)
VALUES (1, 1, 'CASH_ON_DELIVERY', 'PAID', 80, SYSDATE - 8);
INSERT INTO payments (payment_id, order_id, payment_method, payment_status, amount, payment_date, transaction_ref)
VALUES (2, 2, 'CREDIT_CARD', 'PAID', 120, SYSDATE - 5, 'TXN-1');
INSERT INTO payments (payment_id, order_id, payment_method, amount)
VALUES (3, 3, 'WALLET', 120);

INSERT INTO deliveries (delivery_id, order_id, courier_name, tracking_number, delivery_status, shipped_date, delivered_date)
VALUES (1, 1, 'Bosta', 'BST-1', 'DELIVERED', SYSDATE - 9, SYSDATE - 8);
INSERT INTO deliveries (delivery_id, order_id, courier_name, tracking_number, delivery_status, shipped_date)
VALUES (2, 2, 'Aramex', 'ARX-1', 'OUT_FOR_DELIVERY', SYSDATE - 4);

INSERT INTO returns (return_id, order_id, order_detail_id, return_date, return_reason, quantity_returned)
VALUES (1, 1, 2, SYSDATE - 7, 'Package damaged', 1);

INSERT INTO order_status_log (log_id, order_id, old_status, new_status, changed_at, changed_by)
VALUES (1, 1, 'PREPARING', 'SHIPPED', SYSDATE - 9, 'ADMIN');
INSERT INTO order_status_log (log_id, order_id, old_status, new_status, changed_at, changed_by)
VALUES (2, 1, 'SHIPPED', 'DELIVERED', SYSDATE - 8, 'ADMIN');
INSERT INTO order_status_log (log_id, order_id, old_status, new_status, changed_at, changed_by)
VALUES (3, 2, 'PREPARING', 'SHIPPED', SYSDATE - 4, 'ADMIN');
INSERT INTO order_status_log (log_id, order_id, old_status, new_status, changed_at, changed_by)
VALUES (4, 3, 'PENDING', 'PRESCRIPTION_REVIEW', SYSDATE - 2, 'ADMIN');

COMMIT;


-- 5. SELECT, UPDATE and DELETE

-- 5.1 Views.  Expected: 6 medicines (Brufen, Concor and Ventolin are LOW STOCK) and 3 orders.
SELECT * FROM v_valid_medicine_stock ORDER BY medicine_id;
SELECT * FROM v_order_summary ORDER BY order_id;

-- 5.2 Batches that are expired or expire within 60 days.  Expected: AUG-B, PAN-B, CON-A.
SELECT m.medicine_name, b.batch_number, b.quantity_in_stock, b.expiry_date
  FROM medicine_batches b
  JOIN medicines m ON m.medicine_id = b.medicine_id
 WHERE b.expiry_date <= TRUNC(SYSDATE) + 60
 ORDER BY b.expiry_date;

-- 5.3 Number of medicines in each category.  Expected: 5 categories, Analgesic has 2.
SELECT category, COUNT(*) AS medicine_count
  FROM medicines
 GROUP BY category
 ORDER BY category;

-- 5.4 UPDATE and DELETE on a temporary medicine, so the sample data does not change.
INSERT INTO medicines (medicine_id, medicine_name, category, unit_price)
VALUES (99, 'Temporary Medicine', 'Test', 10);

UPDATE medicines
   SET unit_price = 12.50, category = 'Vitamins'
 WHERE medicine_id = 99;

SELECT medicine_id, medicine_name, category, unit_price FROM medicines WHERE medicine_id = 99;

DELETE FROM medicines WHERE medicine_id = 99;

COMMIT;


-- 6. Constraint tests
-- Each statement is invalid on purpose. Expected: 8 lines that start with PASS.

DECLARE
    -- PASS only when the statement fails with the expected Oracle error code.
    PROCEDURE must_fail(p_test VARCHAR2, p_code NUMBER, p_sql VARCHAR2) IS
    BEGIN
        EXECUTE IMMEDIATE p_sql;
        DBMS_OUTPUT.PUT_LINE('FAIL - ' || p_test || ': invalid data was accepted');
    EXCEPTION
        WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE(CASE WHEN SQLCODE = p_code THEN 'PASS - ' ELSE 'FAIL - ' END ||
                                 p_test || ': ' || SQLERRM);
    END;
BEGIN
    must_fail('PRIMARY KEY', -1,
        'INSERT INTO customers (customer_id, first_name, last_name, email, phone) ' ||
        'VALUES (1, ''A'', ''B'', ''new@mail.com'', ''0100'')');
    must_fail('NOT NULL', -1400,
        'INSERT INTO customers (customer_id, last_name, email, phone) ' ||
        'VALUES (90, ''B'', ''new@mail.com'', ''0100'')');
    must_fail('UNIQUE email', -1,
        'INSERT INTO customers (customer_id, first_name, last_name, email, phone) ' ||
        'VALUES (90, ''A'', ''B'', ''ahmed@mail.com'', ''0100'')');
    must_fail('CHECK price', -2290,
        'UPDATE medicines SET unit_price = -5 WHERE medicine_id = 1');
    must_fail('CHECK negative stock', -2290,
        'UPDATE medicine_batches SET quantity_in_stock = -1 WHERE batch_id = 1');
    must_fail('CHECK payment method', -2290,
        'UPDATE payments SET payment_method = ''BITCOIN'' WHERE payment_id = 1');
    must_fail('FOREIGN KEY address of another customer', -2291,
        'INSERT INTO orders (order_id, customer_id, address_id) VALUES (90, 1, 2)');
    must_fail('FOREIGN KEY delete a customer who has orders', -2292,
        'DELETE FROM customers WHERE customer_id = 1');
    ROLLBACK;
END;
/

-- Row counts right after installation.
-- Expected: 4 / 4 / 6 / 8 / 3 / 4 / 2 / 3 / 2 / 1 / 4 in the order below.
SELECT 1 AS n, 'CUSTOMERS' AS table_name, COUNT(*) AS row_count FROM customers
UNION ALL SELECT 2,  'ADDRESSES',        COUNT(*) FROM addresses
UNION ALL SELECT 3,  'MEDICINES',        COUNT(*) FROM medicines
UNION ALL SELECT 4,  'MEDICINE_BATCHES', COUNT(*) FROM medicine_batches
UNION ALL SELECT 5,  'ORDERS',           COUNT(*) FROM orders
UNION ALL SELECT 6,  'ORDER_DETAILS',    COUNT(*) FROM order_details
UNION ALL SELECT 7,  'PRESCRIPTIONS',    COUNT(*) FROM prescriptions
UNION ALL SELECT 8,  'PAYMENTS',         COUNT(*) FROM payments
UNION ALL SELECT 9,  'DELIVERIES',       COUNT(*) FROM deliveries
UNION ALL SELECT 10, 'RETURNS',          COUNT(*) FROM returns
UNION ALL SELECT 11, 'ORDER_STATUS_LOG', COUNT(*) FROM order_status_log
ORDER BY n;
