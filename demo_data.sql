-- DEMO DATA (optional) - sample users, labs, equipment, bookings, tickets.
-- Run AFTER schema.sql:  mysql -u root -p < demo_data.sql
USE smart_lab;

-- Demo users are LOCKED ('!' is not a valid password hash).
-- Run: python manage.py demo-passwords   to give each one a random password.
INSERT INTO users (name, email, password_hash, role_id, dept_id) VALUES
 ('Dr. Meera Rao',   'meera@college.edu',  '!', 2, 1),
 ('Prof. Anil Kumar','anil@college.edu',   '!', 2, 2),
 ('Admin Sharma',    'admin@college.edu',  '!', 4, 1),
 ('Ravi Tech',       'ravi@college.edu',   '!', 3, 1),
 ('Sana Tech',       'sana@college.edu',   '!', 3, 2),
 ('Lucky',           'lucky@college.edu',  '!', 1, 1),
 ('Priya',           'priya@college.edu',  '!', 1, 2);

INSERT INTO labs (lab_name, dept_id, location, capacity, in_charge_id) VALUES
 ('C Programming Lab', 1, 'Block A - 101', 40, 1),
 ('Data Structures Lab',1, 'Block A - 102', 35, 1),
 ('Semiconductor Lab', 2, 'Block B - 201', 30, 2),
 ('Chemistry Lab',     3, 'Block C - 001', 25, 2);

INSERT INTO equipment (lab_id, equip_name, category, serial_no, purchase_date, service_interval_days) VALUES
 (1,'Desktop PC Set A',      'Computer',    'SN-PC-001', '2023-06-10', 180),
 (2,'Desktop PC Set B',      'Computer',    'SN-PC-002', '2023-06-10', 180),
 (3,'Digital Oscilloscope',  'Instrument',  'SN-OSC-001','2022-08-01', 90),
 (3,'Function Generator',    'Instrument',  'SN-FG-001', '2022-08-01', 90),
 (4,'Analytical Balance',    'Instrument',  'SN-AB-001', '2021-01-15', 60),
 (4,'Fume Hood',             'Safety',      'SN-FH-001', '2020-03-20', 120);

INSERT INTO technicians (user_id, specialization) VALUES
 (4, 'Computers and Networking'),
 (5, 'Electronic Instruments');

INSERT INTO maintenance_schedule (equip_id, last_done_date, next_due_date) VALUES
 (1, CURDATE() - INTERVAL 170 DAY, CURDATE() + INTERVAL 10 DAY),
 (2, CURDATE() - INTERVAL 100 DAY, CURDATE() + INTERVAL 80 DAY),
 (3, CURDATE() - INTERVAL 85 DAY,  CURDATE() + INTERVAL 5 DAY),
 (4, CURDATE() - INTERVAL 30 DAY,  CURDATE() + INTERVAL 60 DAY),
 (5, CURDATE() - INTERVAL 55 DAY,  CURDATE() + INTERVAL 3 DAY),
 (6, CURDATE() - INTERVAL 20 DAY,  CURDATE() + INTERVAL 100 DAY);

INSERT INTO spare_parts (part_name, quantity, reorder_level) VALUES
 ('Power Supply Unit', 10, 3),
 ('Probe Set',          6, 2),
 ('Fuse 5A',           50, 10),
 ('RAM 8GB',            8, 2);

-- Bookings via the procedure (shows transaction + notification)
CALL book_lab(6, 1, 1, CURDATE() + INTERVAL 1 DAY, 'C programming practice');
CALL book_lab(7, 3, 2, CURDATE() + INTERVAL 1 DAY, 'Oscilloscope experiment');
CALL book_lab(6, 2, 3, CURDATE() + INTERVAL 2 DAY, 'Linked list lab');
CALL decide_booking(1, 1, 'Approved');
CALL decide_booking(2, 2, 'Approved');

-- Tickets
CALL raise_ticket(3, 7, 'Oscilloscope display flickering', 'High');
CALL raise_ticket(1, 6, 'PC not booting', 'Medium');
CALL assign_ticket(1, 2);
INSERT INTO parts_used (ticket_id, part_id, qty_used) VALUES (1, 2, 1);
UPDATE maintenance_tickets SET status = 'Resolved' WHERE ticket_id = 1;

-- ---------------- QUICK TESTS (run these) --------------
-- SELECT * FROM available_slots WHERE lab_id = 1 LIMIT 10;
-- SELECT * FROM open_tickets;
-- SELECT * FROM lab_utilization;
-- SELECT * FROM faulty_equipment;
-- SELECT * FROM technician_workload;
-- SELECT * FROM notifications ORDER BY created_at DESC;
-- SELECT * FROM audit_log;
-- Test the double-booking trigger (should error):
-- CALL book_lab(7, 1, 1, CURDATE() + INTERVAL 1 DAY, 'duplicate');
