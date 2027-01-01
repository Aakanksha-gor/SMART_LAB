# Smart Lab Booking and Maintenance System

A web app for booking college labs and tracking equipment maintenance.
Built with **Flask (Python)** and **MySQL 8**. DBMS PBL project.

## Features
- Role-based login: Student, Faculty, Technician, Admin
- Lab booking with faculty approval and double-booking prevention
- Fault reporting, technician assignment, ticket tracking
- Preventive maintenance schedule with daily reminders
- Spare-parts stock tracking, notifications, audit log
- Dashboard: lab utilization, most-faulty equipment, technician workload

## Database highlights (MySQL)
Triggers, stored procedures, transactions with rollback, views, indexes,
scheduled event, foreign keys, 3NF schema. See `schema.sql`.

## Security
- Passwords hashed (never stored in plain text); no passwords in the repo
- Secrets live in `.env` (ignored by git)
- CSRF protection on every form, parameterized SQL (no SQL injection)
- Login lockout after 5 failed attempts, 2-hour sessions, HttpOnly cookies
- Role checks on the server for every action
- Self-registration only creates Students; admins create other roles

## Setup
1. Install Python 3.10+ and MySQL 8.
2. `pip install -r requirements.txt`
3. Create the database: `mysql -u root -p < schema.sql`
4. Create a limited MySQL user for the app (do not run the app as root):
   ```sql
   CREATE USER 'lab_app'@'localhost' IDENTIFIED BY 'choose_a_strong_password';
   GRANT SELECT, INSERT, UPDATE, DELETE, EXECUTE ON smart_lab.* TO 'lab_app'@'localhost';
   ```
5. Copy `.env.example` to `.env` and fill in the DB password and a SECRET_KEY
   (generate with `python -c "import secrets; print(secrets.token_hex(32))"`).
6. Enable reminders: `SET GLOBAL event_scheduler = ON;`
7. Create your first admin: `python manage.py create-user` (choose role Admin)
8. Run: `python app.py` and open http://127.0.0.1:5000

### Optional demo data
`mysql -u root -p < demo_data.sql` then `python manage.py demo-passwords`
(prints a random password for each demo user, shown only once).

## Project structure
| File | Purpose |
|------|---------|
| `schema.sql` | Tables, triggers, procedures, views, event, reference data |
| `demo_data.sql` | Optional sample labs, users, bookings |
| `app.py` | Flask routes (one function per page) |
| `db.py` | MySQL connection pool and query helpers |
| `manage.py` | CLI to create users and reset passwords |
| `templates/` | HTML pages (Bootstrap) |

## Deploying for real use
Run behind HTTPS and set `SESSION_COOKIE_SECURE=1`, `FLASK_DEBUG=0`, then use
`gunicorn app:app` instead of `python app.py`.

## Known limitations / future work
- No email verification or "forgot password" email
- Login-attempt counter is in memory (resets on restart)
- No automated tests yet

## License
MIT
