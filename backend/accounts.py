import asyncio
import hashlib
import hmac
import os
import sqlite3
from uuid import uuid4

import msgspec
import config
import db
from web import RequestError, json_response, read_body

# scrypt's cost parameters are stored with each hash, so raising them later leaves earlier passwords readable.
COST, BLOCK, PARALLEL = 2 ** 14, 8, 1


class Credentials(msgspec.Struct):
    email: str
    password: str


def credentials(body):
    # One spelling per address, so Ana@Example.com and ana@example.com are the same account.
    email = body.email.strip().lower()
    local, at, domain = email.partition("@")
    if not at or not local or "." not in domain or len(email) > 254:
        raise RequestError(400, "invalid_request", "Enter a valid email address.")
    if not 8 <= len(body.password) <= 256:
        raise RequestError(400, "invalid_request", "Use a password of 8 to 256 characters.")
    return email, body.password


def password_hash(password, salt, cost=COST, block=BLOCK, parallel=PARALLEL):
    return hashlib.scrypt(password.encode(), salt=salt, n=cost, r=block, p=parallel, dklen=32)


async def register(request):
    email, password = credentials(await read_body(request, Credentials))
    salt = os.urandom(16)
    # scrypt takes tens of milliseconds of CPU on purpose; a thread keeps other requests moving meanwhile.
    digest = await asyncio.to_thread(password_hash, password, salt)
    identity, timestamp = str(uuid4()), config.now()
    try:
        async with db.tx() as connection:
            await connection.execute("INSERT INTO users(id,created_at) VALUES(?,?)", (identity, timestamp))
            await connection.execute("INSERT INTO accounts(user_id,email,password_hash,created_at) VALUES(?,?,?,?)",
                                     (identity, email, f"scrypt${COST}${BLOCK}${PARALLEL}${salt.hex()}${digest.hex()}", timestamp))
    except sqlite3.IntegrityError:
        raise RequestError(409, "email_taken", "An account with this email already exists. Sign in instead.") from None
    return json_response({"user_id": identity}, 201)


async def sign_in(request):
    email, password = credentials(await read_body(request, Credentials))
    rows = await db.rwdb.execute_fetchall("SELECT user_id,password_hash FROM accounts WHERE email=?", (email,))
    if rows:
        _, cost, block, parallel, salt, digest = rows[0]["password_hash"].split("$")
        computed = await asyncio.to_thread(password_hash, password, bytes.fromhex(salt), int(cost), int(block), int(parallel))
        if hmac.compare_digest(computed, bytes.fromhex(digest)):
            return json_response({"user_id": rows[0]["user_id"]})
    raise RequestError(401, "invalid_credentials", "Email or password is incorrect.")
