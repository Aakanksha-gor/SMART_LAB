-- =====================================================
-- Smart Lab Booking and Maintenance System - SCHEMA (MySQL 8+)
-- Run: mysql -u root -p < schema.sql      (safe to run once on a fresh server)
-- Contains: tables, triggers, procedures, views, event + reference data.
-- Demo data is separate: demo_data.sql (optional)
-- =====================================================
CREATE DATABASE IF NOT EXISTS smart_lab;
USE smart_lab;

-- ---------------------- TABLES ----------------------
CREATE TABLE roles (
  role_id   INT AUTO_INCREMENT PRIMARY KEY,
  role_name VARCHAR(30) NOT NULL UNIQUE      -- Student, Faculty, Technician, Admin
);

CREATE TABLE departments (
  dept_id   INT AUTO_INCREMENT PRIMARY KEY,
  dept_name VARCHAR(80) NOT NULL UNIQUE
);

CREATE TABLE users (
  user_id       INT AUTO_INCREMENT PRIMARY KEY,
  name          VARCHAR(80)  NOT NULL,
  email         VARCHAR(100) NOT NULL UNIQUE,
  password_hash VARCHAR(255) NOT NULL,
  is_active     BOOLEAN NOT NULL DEFAULT TRUE,
  role_id       INT NOT NULL,
  dept_id       INT NOT NULL,
  created_at    TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (role_id) REFERENCES roles(role_id),
  FOREIGN KEY (dept_id) REFERENCES departments(dept_id)
);

CREATE TABLE labs (
  lab_id       INT AUTO_INCREMENT PRIMARY KEY,
  lab_name     VARCHAR(80) NOT NULL,
  dept_id      INT NOT NULL,
  location     VARCHAR(100),
  capacity     INT NOT NULL CHECK (capacity > 0),
  in_charge_id INT NOT NULL,                  -- faculty who approves bookings
  status       ENUM('Active','Closed') DEFAULT 'Active',
  FOREIGN KEY (dept_id)      REFERENCES departments(dept_id),
  FOREIGN KEY (in_charge_id) REFERENCES users(user_id)
);

CREATE TABLE equipment (
  equip_id              INT AUTO_INCREMENT PRIMARY KEY,
  lab_id                INT NOT NULL,
  equip_name            VARCHAR(100) NOT NULL,
  category              VARCHAR(50),
  serial_no             VARCHAR(50) UNIQUE,
  purchase_date         DATE,
  service_interval_days INT DEFAULT 90,
  status ENUM('Working','Under Repair','Retired') DEFAULT 'Working',
  FOREIGN KEY (lab_id) REFERENCES labs(lab_id)
);

CREATE TABLE time_slots (
  slot_id    INT AUTO_INCREMENT PRIMARY KEY,
  label      VARCHAR(30) NOT NULL,
  start_time TIME NOT NULL,
  end_time   TIME NOT NULL,
  CHECK (end_time > start_time)
);

CREATE TABLE bookings (
  booking_id   INT AUTO_INCREMENT PRIMARY KEY,
  user_id      INT NOT NULL,
  lab_id       INT NOT NULL,
  slot_id      INT NOT NULL,
  booking_date DATE NOT NULL,
  purpose      VARCHAR(200),
  status ENUM('Pending','Approved','Rejected','Cancelled') DEFAULT 'Pending',
  approved_by  INT NULL,
  created_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id)     REFERENCES users(user_id),
  FOREIGN KEY (lab_id)      REFERENCES labs(lab_id),
  FOREIGN KEY (slot_id)     REFERENCES time_slots(slot_id),
  FOREIGN KEY (approved_by) REFERENCES users(user_id),
  INDEX idx_lab_date (lab_id, booking_date)   -- fast availability checks
);

CREATE TABLE technicians (
  tech_id        INT AUTO_INCREMENT PRIMARY KEY,
  user_id        INT NOT NULL UNIQUE,
  specialization VARCHAR(80),
  FOREIGN KEY (user_id) REFERENCES users(user_id)
);

CREATE TABLE maintenance_tickets (
  ticket_id   INT AUTO_INCREMENT PRIMARY KEY,
  equip_id    INT NOT NULL,
  reported_by INT NOT NULL,
  assigned_to INT NULL,                       -- technicians.tech_id
  issue       VARCHAR(300) NOT NULL,
  priority    ENUM('Low','Medium','High') DEFAULT 'Medium',
  status      ENUM('Open','In Progress','Resolved') DEFAULT 'Open',
  opened_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  resolved_at TIMESTAMP NULL,
  FOREIGN KEY (equip_id)    REFERENCES equipment(equip_id),
  FOREIGN KEY (reported_by) REFERENCES users(user_id),
  FOREIGN KEY (assigned_to) REFERENCES technicians(tech_id),
  INDEX idx_ticket_status (status)
);

CREATE TABLE maintenance_schedule (
  schedule_id    INT AUTO_INCREMENT PRIMARY KEY,
  equip_id       INT NOT NULL UNIQUE,
  last_done_date DATE,
  next_due_date  DATE NOT NULL,
  FOREIGN KEY (equip_id) REFERENCES equipment(equip_id)
);

CREATE TABLE spare_parts (
  part_id       INT AUTO_INCREMENT PRIMARY KEY,
  part_name     VARCHAR(80) NOT NULL,
  quantity      INT NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  reorder_level INT DEFAULT 5
);

CREATE TABLE parts_used (
  id        INT AUTO_INCREMENT PRIMARY KEY,
  ticket_id INT NOT NULL,
  part_id   INT NOT NULL,
  qty_used  INT NOT NULL CHECK (qty_used > 0),
  used_at   TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (ticket_id) REFERENCES maintenance_tickets(ticket_id),
  FOREIGN KEY (part_id)   REFERENCES spare_parts(part_id)
);

CREATE TABLE notifications (
  notif_id   INT AUTO_INCREMENT PRIMARY KEY,
  user_id    INT NOT NULL,
  message    VARCHAR(255) NOT NULL,
  is_read    BOOLEAN DEFAULT FALSE,
  created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
  FOREIGN KEY (user_id) REFERENCES users(user_id)
);

CREATE TABLE audit_log (
  log_id     INT AUTO_INCREMENT PRIMARY KEY,
  table_name VARCHAR(50),
  record_id  INT,
  action     VARCHAR(30),
  changed_by INT NULL,
  details    VARCHAR(255),
  changed_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- ---------------------- TRIGGERS ----------------------
DELIMITER $$

-- 1. Block double booking
CREATE TRIGGER trg_no_double_booking
BEFORE INSERT ON bookings
FOR EACH ROW
BEGIN
  IF EXISTS (SELECT 1 FROM bookings
             WHERE lab_id = NEW.lab_id AND slot_id = NEW.slot_id
               AND booking_date = NEW.booking_date
               AND status IN ('Pending','Approved')) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lab already booked for this slot';
  END IF;
  IF NEW.booking_date < CURDATE() THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot book a past date';
  END IF;
END$$

-- 2. Ticket opened -> equipment Under Repair
CREATE TRIGGER trg_ticket_open
AFTER INSERT ON maintenance_tickets
FOR EACH ROW
BEGIN
  UPDATE equipment SET status = 'Under Repair' WHERE equip_id = NEW.equip_id;
END$$

-- 3. Ticket resolved -> timestamp + equipment Working
CREATE TRIGGER trg_ticket_before_update
BEFORE UPDATE ON maintenance_tickets
FOR EACH ROW
BEGIN
  IF NEW.status = 'Resolved' AND OLD.status <> 'Resolved' THEN
    SET NEW.resolved_at = NOW();
  END IF;
END$$

CREATE TRIGGER trg_ticket_after_update
AFTER UPDATE ON maintenance_tickets
FOR EACH ROW
BEGIN
  IF NEW.status = 'Resolved' AND OLD.status <> 'Resolved' THEN
    UPDATE equipment SET status = 'Working' WHERE equip_id = NEW.equip_id;
    UPDATE maintenance_schedule
       SET last_done_date = CURDATE(),
           next_due_date  = DATE_ADD(CURDATE(), INTERVAL
             (SELECT service_interval_days FROM equipment WHERE equip_id = NEW.equip_id) DAY)
     WHERE equip_id = NEW.equip_id;
  END IF;
END$$

-- 4. Parts stock check and deduction
CREATE TRIGGER trg_parts_before
BEFORE INSERT ON parts_used
FOR EACH ROW
BEGIN
  IF (SELECT quantity FROM spare_parts WHERE part_id = NEW.part_id) < NEW.qty_used THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Not enough spare parts in stock';
  END IF;
END$$

CREATE TRIGGER trg_parts_after
AFTER INSERT ON parts_used
FOR EACH ROW
BEGIN
  UPDATE spare_parts SET quantity = quantity - NEW.qty_used WHERE part_id = NEW.part_id;
END$$

-- 5. Audit booking status changes
CREATE TRIGGER trg_booking_audit
AFTER UPDATE ON bookings
FOR EACH ROW
BEGIN
  IF OLD.status <> NEW.status THEN
    INSERT INTO audit_log (table_name, record_id, action, changed_by, details)
    VALUES ('bookings', NEW.booking_id, 'STATUS_CHANGE', NEW.approved_by,
            CONCAT(OLD.status, ' -> ', NEW.status));
  END IF;
END$$

-- ------------------ STORED PROCEDURES -----------------
-- Booking with transaction: booking + notification, rollback on any error
CREATE PROCEDURE book_lab(IN p_user INT, IN p_lab INT, IN p_slot INT,
                          IN p_date DATE, IN p_purpose VARCHAR(200))
BEGIN
  DECLARE v_incharge INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;
    SELECT in_charge_id INTO v_incharge FROM labs
     WHERE lab_id = p_lab AND status = 'Active';
    IF v_incharge IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Lab not available';
    END IF;

    INSERT INTO bookings (user_id, lab_id, slot_id, booking_date, purpose)
    VALUES (p_user, p_lab, p_slot, p_date, p_purpose);

    INSERT INTO notifications (user_id, message)
    VALUES (v_incharge, CONCAT('New booking request for ', p_date, ' (booking #', LAST_INSERT_ID(), ')'));
  COMMIT;
END$$

CREATE PROCEDURE decide_booking(IN p_booking INT, IN p_approver INT, IN p_decision VARCHAR(10))
BEGIN
  DECLARE v_user INT;
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  IF p_decision NOT IN ('Approved','Rejected') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision must be Approved or Rejected';
  END IF;

  START TRANSACTION;
    SELECT user_id INTO v_user FROM bookings
     WHERE booking_id = p_booking AND status = 'Pending' FOR UPDATE;
    IF v_user IS NULL THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Booking is not pending';
    END IF;
    UPDATE bookings SET status = p_decision, approved_by = p_approver
     WHERE booking_id = p_booking;
    INSERT INTO notifications (user_id, message)
    VALUES (v_user, CONCAT('Your booking #', p_booking, ' was ', p_decision));
  COMMIT;
END$$

CREATE PROCEDURE raise_ticket(IN p_equip INT, IN p_user INT, IN p_issue VARCHAR(300), IN p_priority VARCHAR(10))
BEGIN
  INSERT INTO maintenance_tickets (equip_id, reported_by, issue, priority)
  VALUES (p_equip, p_user, p_issue, p_priority);
  INSERT INTO notifications (user_id, message)
  SELECT u.user_id, CONCAT('New fault ticket #', LAST_INSERT_ID(), ' raised')
    FROM users u JOIN roles r ON r.role_id = u.role_id WHERE r.role_name = 'Admin';
END$$

CREATE PROCEDURE assign_ticket(IN p_ticket INT, IN p_tech INT)
BEGIN
  UPDATE maintenance_tickets SET assigned_to = p_tech, status = 'In Progress'
   WHERE ticket_id = p_ticket;
  INSERT INTO notifications (user_id, message)
  SELECT user_id, CONCAT('Ticket #', p_ticket, ' assigned to you')
    FROM technicians WHERE tech_id = p_tech;
END$$

-- ---------------------- EVENT -------------------------
-- Needs: SET GLOBAL event_scheduler = ON;
CREATE EVENT ev_service_reminders
ON SCHEDULE EVERY 1 DAY
DO
BEGIN
  INSERT INTO notifications (user_id, message)
  SELECT l.in_charge_id,
         CONCAT('Service due on ', ms.next_due_date, ' for ', e.equip_name)
    FROM maintenance_schedule ms
    JOIN equipment e ON e.equip_id = ms.equip_id
    JOIN labs l      ON l.lab_id   = e.lab_id
   WHERE ms.next_due_date <= DATE_ADD(CURDATE(), INTERVAL 7 DAY)
     AND e.status <> 'Retired';
END$$

DELIMITER ;

-- ----------------------- VIEWS ------------------------
-- Free slots for the next 7 days
CREATE VIEW available_slots AS
WITH RECURSIVE d AS (
  SELECT CURDATE() AS dt
  UNION ALL
  SELECT dt + INTERVAL 1 DAY FROM d WHERE dt < CURDATE() + INTERVAL 6 DAY
)
SELECT l.lab_id, l.lab_name, d.dt AS slot_date, t.slot_id, t.label
  FROM labs l
  CROSS JOIN d
  CROSS JOIN time_slots t
  LEFT JOIN bookings b
         ON b.lab_id = l.lab_id AND b.slot_id = t.slot_id
        AND b.booking_date = d.dt AND b.status IN ('Pending','Approved')
 WHERE b.booking_id IS NULL AND l.status = 'Active';

CREATE VIEW open_tickets AS
SELECT t.ticket_id, e.equip_name, l.lab_name, t.issue, t.priority, t.status,
       u.name AS reported_by, tu.name AS technician, t.opened_at
  FROM maintenance_tickets t
  JOIN equipment e ON e.equip_id = t.equip_id
  JOIN labs l      ON l.lab_id   = e.lab_id
  JOIN users u     ON u.user_id  = t.reported_by
  LEFT JOIN technicians te ON te.tech_id = t.assigned_to
  LEFT JOIN users tu       ON tu.user_id = te.user_id
 WHERE t.status <> 'Resolved';

CREATE VIEW lab_utilization AS
SELECT l.lab_id, l.lab_name,
       COUNT(b.booking_id) AS total_bookings,
       ROUND(100 * COUNT(b.booking_id) /
             ((SELECT COUNT(*) FROM time_slots) * 30), 1) AS utilization_pct_30d
  FROM labs l
  LEFT JOIN bookings b ON b.lab_id = l.lab_id AND b.status = 'Approved'
       AND b.booking_date >= CURDATE() - INTERVAL 30 DAY
 GROUP BY l.lab_id, l.lab_name;

CREATE VIEW faulty_equipment AS
SELECT e.equip_id, e.equip_name, l.lab_name, COUNT(t.ticket_id) AS fault_count
  FROM equipment e
  JOIN labs l ON l.lab_id = e.lab_id
  JOIN maintenance_tickets t ON t.equip_id = e.equip_id
 GROUP BY e.equip_id, e.equip_name, l.lab_name
 ORDER BY fault_count DESC;

CREATE VIEW technician_workload AS
SELECT te.tech_id, u.name,
       SUM(t.status = 'In Progress') AS active_tickets,
       SUM(t.status = 'Resolved')    AS resolved_tickets
  FROM technicians te
  JOIN users u ON u.user_id = te.user_id
  LEFT JOIN maintenance_tickets t ON t.assigned_to = te.tech_id
 GROUP BY te.tech_id, u.name;

-- ------------------ REFERENCE DATA --------------------
INSERT INTO roles (role_name) VALUES ('Student'),('Faculty'),('Technician'),('Admin');

INSERT INTO departments (dept_name) VALUES
 ('Computer Science'),('Electronics'),('Chemistry');

INSERT INTO time_slots (label, start_time, end_time) VALUES
 ('9:00-11:00',  '09:00', '11:00'),
 ('11:00-13:00', '11:00', '13:00'),
 ('14:00-16:00', '14:00', '16:00'),
 ('16:00-18:00', '16:00', '18:00');
