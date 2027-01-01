"""
Smart Lab Booking and Maintenance System
Flask (Python) + MySQL.   Setup steps are in README.md
"""
import os
import time
from datetime import timedelta
from functools import wraps

from flask import (Flask, flash, redirect, render_template, request,
                   session, url_for)
from flask_wtf.csrf import CSRFProtect
from werkzeug.security import check_password_hash, generate_password_hash

from db import Error, call_proc, execute, query

app = Flask(__name__)

# ---------- CONFIG (all secrets come from the .env file) ----------
if not os.getenv("SECRET_KEY"):
    raise SystemExit("SECRET_KEY missing. Copy .env.example to .env and set it.")
app.config.update(
    SECRET_KEY=os.environ["SECRET_KEY"],
    SESSION_COOKIE_HTTPONLY=True,        # JavaScript cannot read the cookie
    SESSION_COOKIE_SAMESITE="Lax",       # blocks most cross-site attacks
    SESSION_COOKIE_SECURE=os.getenv("SESSION_COOKIE_SECURE") == "1",
    PERMANENT_SESSION_LIFETIME=timedelta(hours=2),
)
CSRFProtect(app)   # every POST form must carry a valid csrf_token

# ---------- LOGIN PROTECTION: lock after 5 wrong tries for 10 minutes ----------
FAILED = {}                    # (email, ip) -> [count, first_failure_time]
MAX_TRIES, LOCK_SECONDS = 5, 600


def is_locked(key):
    rec = FAILED.get(key)
    if not rec:
        return False
    if time.time() - rec[1] > LOCK_SECONDS:
        FAILED.pop(key, None)
        return False
    return rec[0] >= MAX_TRIES


def record_failure(key):
    rec = FAILED.setdefault(key, [0, time.time()])
    rec[0] += 1


# ---------- HELPERS ----------
def login_required(f):
    @wraps(f)
    def wrapper(*a, **kw):
        if "user_id" not in session:
            return redirect(url_for("login"))
        return f(*a, **kw)
    return wrapper


def roles_required(*roles):
    def deco(f):
        @wraps(f)
        def wrapper(*a, **kw):
            if session.get("role") not in roles:
                flash("You do not have access to that page.", "danger")
                return redirect(url_for("dashboard"))
            return f(*a, **kw)
        return wrapper
    return deco


def valid_password(pw):
    return len(pw) >= 8 and any(c.isdigit() for c in pw) and any(c.isalpha() for c in pw)


PASSWORD_RULE = "Password must be at least 8 characters with letters and numbers."


@app.context_processor
def inject_unread():
    if "user_id" in session:
        try:
            r = query("SELECT COUNT(*) AS c FROM notifications WHERE user_id=%s AND is_read=0",
                      (session["user_id"],), one=True)
            return {"unread": r["c"]}
        except Error:
            pass
    return {"unread": 0}


# ---------- AUTH: login / register / change password ----------
@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        email = request.form["email"].strip().lower()
        key = (email, request.remote_addr)
        if is_locked(key):
            flash("Too many failed attempts. Try again in 10 minutes.", "danger")
            return render_template("login.html")
        user = query("""SELECT u.user_id, u.name, u.password_hash, u.is_active, r.role_name
                        FROM users u JOIN roles r ON r.role_id = u.role_id
                        WHERE u.email=%s""", (email,), one=True)
        if user and user["is_active"] and check_password_hash(user["password_hash"],
                                                              request.form["password"]):
            FAILED.pop(key, None)
            session.clear()
            session.permanent = True
            session.update(user_id=user["user_id"], name=user["name"], role=user["role_name"])
            return redirect(url_for("dashboard"))
        record_failure(key)
        flash("Wrong email or password.", "danger")   # same message for all failures
    return render_template("login.html")


@app.route("/register", methods=["GET", "POST"])
def register():
    """Self-registration always creates a STUDENT. Other roles are made by an admin."""
    depts = query("SELECT * FROM departments ORDER BY dept_name")
    if request.method == "POST":
        name = request.form["name"].strip()
        email = request.form["email"].strip().lower()
        pw = request.form["password"]
        if not name or "@" not in email:
            flash("Enter a valid name and email.", "danger")
        elif pw != request.form["confirm"]:
            flash("Passwords do not match.", "danger")
        elif not valid_password(pw):
            flash(PASSWORD_RULE, "danger")
        else:
            try:
                execute("""INSERT INTO users (name,email,password_hash,role_id,dept_id)
                           VALUES (%s,%s,%s,(SELECT role_id FROM roles WHERE role_name='Student'),%s)""",
                        (name, email, generate_password_hash(pw), request.form["dept_id"]))
                flash("Account created. Please log in.", "success")
                return redirect(url_for("login"))
            except Error:
                flash("That email is already registered.", "danger")
    return render_template("register.html", depts=depts)


@app.route("/change_password", methods=["GET", "POST"])
@login_required
def change_password():
    if request.method == "POST":
        user = query("SELECT password_hash FROM users WHERE user_id=%s",
                     (session["user_id"],), one=True)
        if not check_password_hash(user["password_hash"], request.form["current"]):
            flash("Current password is wrong.", "danger")
        elif request.form["new"] != request.form["confirm"]:
            flash("New passwords do not match.", "danger")
        elif not valid_password(request.form["new"]):
            flash(PASSWORD_RULE, "danger")
        else:
            execute("UPDATE users SET password_hash=%s WHERE user_id=%s",
                    (generate_password_hash(request.form["new"]), session["user_id"]))
            flash("Password changed.", "success")
            return redirect(url_for("dashboard"))
    return render_template("change_password.html")


@app.route("/logout", methods=["POST"])
def logout():
    session.clear()
    return redirect(url_for("login"))


# ---------- ADMIN: manage users ----------
@app.route("/users", methods=["GET", "POST"])
@login_required
@roles_required("Admin")
def users():
    if request.method == "POST":
        f = request.form
        pw = f["password"]
        if not valid_password(pw):
            flash(PASSWORD_RULE, "danger")
        else:
            try:
                execute("INSERT INTO users (name,email,password_hash,role_id,dept_id) VALUES (%s,%s,%s,%s,%s)",
                        (f["name"].strip(), f["email"].strip().lower(),
                         generate_password_hash(pw), f["role_id"], f["dept_id"]))
                role = query("SELECT role_name FROM roles WHERE role_id=%s", (f["role_id"],), one=True)
                if role["role_name"] == "Technician":
                    uid = query("SELECT user_id FROM users WHERE email=%s",
                                (f["email"].strip().lower(),), one=True)["user_id"]
                    execute("INSERT INTO technicians (user_id, specialization) VALUES (%s,%s)",
                            (uid, f.get("specialization", "")))
                flash("User created.", "success")
            except Error:
                flash("Could not create user (email already used?).", "danger")
    rows = query("""SELECT u.user_id, u.name, u.email, u.is_active, r.role_name, d.dept_name
                    FROM users u JOIN roles r ON r.role_id=u.role_id
                    JOIN departments d ON d.dept_id=u.dept_id ORDER BY r.role_name, u.name""")
    return render_template("users.html", rows=rows,
                           roles=query("SELECT * FROM roles"),
                           depts=query("SELECT * FROM departments"))


@app.route("/users/<int:user_id>/toggle", methods=["POST"])
@login_required
@roles_required("Admin")
def toggle_user(user_id):
    if user_id == session["user_id"]:
        flash("You cannot disable your own account.", "danger")
    else:
        execute("UPDATE users SET is_active = NOT is_active WHERE user_id=%s", (user_id,))
        flash("User status changed.", "info")
    return redirect(url_for("users"))


# ---------- DASHBOARD / REPORTS (uses the MySQL VIEWS) ----------
@app.route("/")
@login_required
def dashboard():
    stats = {
        "pending": query("SELECT COUNT(*) AS c FROM bookings WHERE status='Pending'", one=True)["c"],
        "open_tickets": query("SELECT COUNT(*) AS c FROM open_tickets", one=True)["c"],
        "repair": query("SELECT COUNT(*) AS c FROM equipment WHERE status='Under Repair'", one=True)["c"],
        "labs": query("SELECT COUNT(*) AS c FROM labs WHERE status='Active'", one=True)["c"],
    }
    due = query("""SELECT e.equip_name, l.lab_name, ms.next_due_date
                   FROM maintenance_schedule ms
                   JOIN equipment e ON e.equip_id = ms.equip_id
                   JOIN labs l ON l.lab_id = e.lab_id
                   WHERE ms.next_due_date <= CURDATE() + INTERVAL 14 DAY
                   ORDER BY ms.next_due_date""")
    return render_template("dashboard.html", stats=stats, due=due,
                           util=query("SELECT * FROM lab_utilization"),
                           faulty=query("SELECT * FROM faulty_equipment LIMIT 5"),
                           workload=query("SELECT * FROM technician_workload"))


# ---------- BOOKING MODULE ----------
@app.route("/book", methods=["GET", "POST"])
@login_required
@roles_required("Student", "Faculty")
def book():
    if request.method == "POST":
        try:
            call_proc("book_lab", (session["user_id"], request.form["lab_id"],
                                   request.form["slot_id"], request.form["date"],
                                   request.form["purpose"].strip()))
            flash("Booking request sent for approval.", "success")
            return redirect(url_for("my_bookings"))
        except Error as e:
            flash(e.msg, "danger")
    selected = request.args.get("lab_id")
    available = query("SELECT * FROM available_slots WHERE lab_id=%s ORDER BY slot_date, slot_id",
                      (selected,)) if selected else []
    return render_template("book.html",
                           labs=query("SELECT lab_id, lab_name FROM labs WHERE status='Active'"),
                           slots=query("SELECT slot_id, label FROM time_slots ORDER BY start_time"),
                           available=available, selected=selected)


@app.route("/my_bookings")
@login_required
def my_bookings():
    rows = query("""SELECT b.booking_id, l.lab_name, t.label, b.booking_date, b.purpose, b.status
                    FROM bookings b JOIN labs l ON l.lab_id = b.lab_id
                    JOIN time_slots t ON t.slot_id = b.slot_id
                    WHERE b.user_id=%s ORDER BY b.booking_date DESC""", (session["user_id"],))
    return render_template("my_bookings.html", rows=rows)


@app.route("/cancel/<int:booking_id>", methods=["POST"])
@login_required
def cancel(booking_id):
    execute("""UPDATE bookings SET status='Cancelled'
               WHERE booking_id=%s AND user_id=%s AND status IN ('Pending','Approved')""",
            (booking_id, session["user_id"]))
    flash("Booking cancelled.", "info")
    return redirect(url_for("my_bookings"))


@app.route("/approvals")
@login_required
@roles_required("Faculty", "Admin")
def approvals():
    sql = """SELECT b.booking_id, u.name AS requested_by, l.lab_name, t.label,
                    b.booking_date, b.purpose
             FROM bookings b JOIN users u ON u.user_id = b.user_id
             JOIN labs l ON l.lab_id = b.lab_id
             JOIN time_slots t ON t.slot_id = b.slot_id
             WHERE b.status='Pending'"""
    params = ()
    if session["role"] == "Faculty":       # faculty only see labs they are in charge of
        sql += " AND l.in_charge_id=%s"
        params = (session["user_id"],)
    return render_template("approvals.html", rows=query(sql + " ORDER BY b.booking_date", params))


@app.route("/decide/<int:booking_id>/<decision>", methods=["POST"])
@login_required
@roles_required("Faculty", "Admin")
def decide(booking_id, decision):
    if decision not in ("Approved", "Rejected"):
        flash("Invalid decision.", "danger")
        return redirect(url_for("approvals"))
    if session["role"] == "Faculty":       # server-side check: only YOUR lab
        owner = query("""SELECT 1 AS ok FROM bookings b JOIN labs l ON l.lab_id=b.lab_id
                         WHERE b.booking_id=%s AND l.in_charge_id=%s""",
                      (booking_id, session["user_id"]), one=True)
        if not owner:
            flash("You are not in charge of that lab.", "danger")
            return redirect(url_for("approvals"))
    try:
        call_proc("decide_booking", (booking_id, session["user_id"], decision))
        flash(f"Booking {decision.lower()}.", "success")
    except Error as e:
        flash(e.msg, "danger")
    return redirect(url_for("approvals"))


# ---------- EQUIPMENT + MAINTENANCE MODULE ----------
@app.route("/equipment")
@login_required
def equipment():
    rows = query("""SELECT e.equip_id, e.equip_name, e.category, e.status, l.lab_name, ms.next_due_date
                    FROM equipment e JOIN labs l ON l.lab_id = e.lab_id
                    LEFT JOIN maintenance_schedule ms ON ms.equip_id = e.equip_id
                    ORDER BY l.lab_name, e.equip_name""")
    return render_template("equipment.html", rows=rows)


@app.route("/report_fault", methods=["GET", "POST"])
@login_required
def report_fault():
    if request.method == "POST":
        if request.form["priority"] not in ("Low", "Medium", "High"):
            flash("Invalid priority.", "danger")
        else:
            try:
                call_proc("raise_ticket", (request.form["equip_id"], session["user_id"],
                                           request.form["issue"].strip(), request.form["priority"]))
                flash("Fault reported. A technician will be assigned.", "success")
                return redirect(url_for("equipment"))
            except Error as e:
                flash(e.msg, "danger")
    eq = query("""SELECT e.equip_id, CONCAT(l.lab_name, ' - ', e.equip_name) AS name
                  FROM equipment e JOIN labs l ON l.lab_id = e.lab_id
                  WHERE e.status <> 'Retired' ORDER BY name""")
    return render_template("report_fault.html", eq=eq)


@app.route("/tickets")
@login_required
@roles_required("Admin", "Technician")
def tickets():
    rows = query("""SELECT t.ticket_id, e.equip_name, l.lab_name, t.issue, t.priority, t.status,
                           u.name AS reported_by, tu.name AS technician, te.user_id AS tech_user,
                           t.opened_at
                    FROM maintenance_tickets t
                    JOIN equipment e ON e.equip_id = t.equip_id
                    JOIN labs l ON l.lab_id = e.lab_id
                    JOIN users u ON u.user_id = t.reported_by
                    LEFT JOIN technicians te ON te.tech_id = t.assigned_to
                    LEFT JOIN users tu ON tu.user_id = te.user_id
                    ORDER BY t.status = 'Resolved', t.opened_at DESC""")
    techs = query("SELECT te.tech_id, u.name FROM technicians te JOIN users u ON u.user_id = te.user_id "
                  "WHERE u.is_active = 1")
    return render_template("tickets.html", rows=rows, techs=techs)


@app.route("/assign/<int:ticket_id>", methods=["POST"])
@login_required
@roles_required("Admin")
def assign(ticket_id):
    call_proc("assign_ticket", (ticket_id, request.form["tech_id"]))
    flash("Technician assigned.", "success")
    return redirect(url_for("tickets"))


@app.route("/resolve/<int:ticket_id>", methods=["POST"])
@login_required
@roles_required("Admin", "Technician")
def resolve(ticket_id):
    # Technicians can only close tickets assigned to THEM; admin can close any.
    # The MySQL trigger then sets the equipment back to Working.
    if session["role"] == "Admin":
        n = execute("UPDATE maintenance_tickets SET status='Resolved' "
                    "WHERE ticket_id=%s AND status <> 'Resolved'", (ticket_id,))
    else:
        n = execute("""UPDATE maintenance_tickets SET status='Resolved'
                       WHERE ticket_id=%s AND status <> 'Resolved'
                         AND assigned_to = (SELECT tech_id FROM technicians WHERE user_id=%s)""",
                    (ticket_id, session["user_id"]))
    flash("Ticket resolved." if n else "You cannot resolve that ticket.", "success" if n else "danger")
    return redirect(url_for("tickets"))


# ---------- NOTIFICATIONS + AUDIT ----------
@app.route("/notifications")
@login_required
def notifications():
    rows = query("SELECT * FROM notifications WHERE user_id=%s ORDER BY created_at DESC LIMIT 50",
                 (session["user_id"],))
    execute("UPDATE notifications SET is_read=1 WHERE user_id=%s", (session["user_id"],))
    return render_template("notifications.html", rows=rows)


@app.route("/audit")
@login_required
@roles_required("Admin")
def audit():
    return render_template("audit.html",
                           rows=query("SELECT * FROM audit_log ORDER BY changed_at DESC LIMIT 100"))


if __name__ == "__main__":
    app.run(debug=os.getenv("FLASK_DEBUG") == "1")
