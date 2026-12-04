import pytest
import db
from test_foundation import client


def bearer(response):
    return {'Authorization': 'Bearer ' + response.json()['user_id']}


async def test_register_then_sign_in_reaches_the_same_journal(client):
    created = await client.post('/v1/accounts', json={'email': ' Ana@Example.com ', 'password': 'correct horse'})
    assert created.status_code == 201
    me = (await client.get('/v1/me', headers=bearer(created))).json()
    assert me['email'] == 'ana@example.com' and me['user_id'] == created.json()['user_id']
    signed_in = await client.post('/v1/sessions', json={'email': 'ANA@example.com', 'password': 'correct horse'})
    assert signed_in.status_code == 200 and signed_in.json() == created.json()
    stored = (await db.rwdb.execute_fetchall('SELECT password_hash FROM accounts'))[0]['password_hash']
    assert stored.startswith('scrypt$') and 'correct horse' not in stored


async def test_an_email_has_one_account(client):
    assert (await client.post('/v1/accounts', json={'email': 'ana@example.com', 'password': 'first password'})).status_code == 201
    taken = await client.post('/v1/accounts', json={'email': 'ANA@example.com', 'password': 'other password'})
    assert taken.status_code == 409 and taken.json()['error'] == 'email_taken'
    assert len(await db.rwdb.execute_fetchall('SELECT * FROM users')) == 1


@pytest.mark.parametrize('email,password', [('ana@example.com', 'wrong password'), ('nobody@example.com', 'correct horse')])
async def test_wrong_password_and_unknown_email_get_one_answer(client, email, password):
    await client.post('/v1/accounts', json={'email': 'ana@example.com', 'password': 'correct horse'})
    response = await client.post('/v1/sessions', json={'email': email, 'password': password})
    assert response.status_code == 401 and response.json()['error'] == 'invalid_credentials'


@pytest.mark.parametrize('body', [{'email': 'ana', 'password': 'long enough'}, {'email': 'ana@example', 'password': 'long enough'},
                                  {'email': 'ana@example.com', 'password': 'short'}, {'email': 'ana@example.com'}, {}])
async def test_invalid_credentials_create_nothing(client, body):
    for path in ('/v1/accounts', '/v1/sessions'):
        assert (await client.post(path, json=body)).status_code == 400
    assert not await db.rwdb.execute_fetchall('SELECT * FROM accounts')


async def test_deleting_the_journal_frees_the_email(client):
    created = await client.post('/v1/accounts', json={'email': 'ana@example.com', 'password': 'correct horse'})
    assert (await client.delete('/v1/me', headers=bearer(created))).status_code == 204
    assert not await db.rwdb.execute_fetchall('SELECT * FROM accounts')
    assert (await client.post('/v1/sessions', json={'email': 'ana@example.com', 'password': 'correct horse'})).status_code == 401
    again = await client.post('/v1/accounts', json={'email': 'ana@example.com', 'password': 'correct horse'})
    assert again.status_code == 201 and again.json() != created.json()
