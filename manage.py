"""
Command line tool for setting up users safely (no passwords stored in code).

  python manage.py create-user      -> create any user (asks for details, hidden password)
  python manage.py set-password     -> reset a user's password
  python manage.py demo-passwords   -> give random passwords to the locked demo users
"""
import getpass
import secrets
import sys

from werkzeug.security import generate_password_hash

from db import execute, query


def ask_password():
    while True:
        p1 = getpass.getpass("Password (min 8 chars): ")
        if len(p1) < 8:
            print("Too short."); continue
        if p1 != getpass.getpass("Repeat password: "):
            print("Passwords do not match."); continue
        return p1


def create_user():
    name = input("Full name: ").strip()
    email = input("Email: ").strip().lower()
    roles = {r["role_name"]: r["role_id"] for r in query("SELECT * FROM roles")}
    depts = query("SELECT * FROM departments")
    role = input(f"Role {list(roles)}: ").strip().title()
    print("Departments:", ", ".join(f"{d['dept_id']}={d['dept_name']}" for d in depts))
    dept = int(input("Department id: "))
    if role not in roles:
        sys.exit("Unknown role.")
    execute("INSERT INTO users (name,email,password_hash,role_id,dept_id) VALUES (%s,%s,%s,%s,%s)",
            (name, email, generate_password_hash(ask_password()), roles[role], dept))
    if role == "Technician":
        uid = query("SELECT user_id FROM users WHERE email=%s", (email,), one=True)["user_id"]
        execute("INSERT INTO technicians (user_id, specialization) VALUES (%s,%s)",
                (uid, input("Specialization: ").strip()))
    print("User created.")


def set_password():
    email = input("Email: ").strip().lower()
    n = execute("UPDATE users SET password_hash=%s WHERE email=%s",
                (generate_password_hash(ask_password()), email))
    print("Password updated." if n else "No such user.")


def demo_passwords():
    users = query("SELECT user_id, email FROM users WHERE password_hash='!'")
    if not users:
        print("No locked demo users found."); return
    print("Write these down - they are shown only once:\n")
    for u in users:
        pw = secrets.token_urlsafe(9)
        execute("UPDATE users SET password_hash=%s WHERE user_id=%s",
                (generate_password_hash(pw), u["user_id"]))
        print(f"  {u['email']:<24} {pw}")


COMMANDS = {"create-user": create_user, "set-password": set_password,
            "demo-passwords": demo_passwords}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in COMMANDS:
        sys.exit(__doc__)
    COMMANDS[sys.argv[1]]()
