import base64
import json
from uuid import uuid4

import httpx
import pytest
import config
import db
import providers
import tasks
import visuals
from test_foundation import client, credential
from test_photos import PNG


async def dream(client, headers=None):
    headers = headers or credential()
    path = f'/v1/dreams/{uuid4()}'
    response = await client.put(path, headers=headers, json={'base_revision': 0, 'text': 'A paper boat beneath a golden moon.', 'dream_date': '2026-12-02', 'source': 'text',
                                                           'permissions': {'analysis': False, 'patterns': False, 'history': False}})
    assert response.status_code == 201
    return headers, path


def body():
    return {'request_id': str(uuid4()), 'base_revision': 1, 'scene': 'A paper boat floats on a moonlit pond.'}


@pytest.fixture
def image_provider(monkeypatch):
    calls = []
    async def generate(scene, model, location):
        calls.append((scene, model, location))
        return PNG, 'image/png'
    monkeypatch.setattr(providers, 'generate_image', generate)
    monkeypatch.setattr(tasks, 'handlers', {'generate_image': visuals.generate})
    return calls


async def test_generate_repeat_read_delete_and_unchanged_dream(client, image_provider):
    headers, path = await dream(client)
    before = (await client.get(path, headers=headers)).json()['dream']
    value = body()
    response = await client.post(path+'/visuals', headers=headers, json=value)
    assert response.status_code == 202
    item = response.json()['visuals'][0]
    assert not item['ready'] and item['creative_interpretation'] and item['task']['status'] == 'waiting'
    assert (await client.post(path+'/visuals', headers=headers, json=value)).status_code == 200
    assert await tasks.run_once() and len(image_provider) == 1
    result = (await client.get(path+'/visuals', headers=headers)).json()['visuals'][0]
    assert result['ready'] and result['task']['status'] == 'completed'
    image = await client.get(path+'/visuals/'+value['request_id'], headers=headers)
    assert image.content == PNG and image.headers['cache-control'] == 'no-store'
    assert (await client.get(path, headers=headers)).json()['dream'] == before
    assert (await client.post(path+'/visuals', headers=headers, json=value)).status_code == 200
    assert not await tasks.run_once()
    assert (await client.delete(path+'/visuals/'+value['request_id'], headers=headers)).status_code == 204
    assert (await client.get(path+'/visuals', headers=headers)).json()['visuals'] == []
    assert (await client.post(path+'/visuals', headers=headers, json=value)).status_code == 409


async def test_owner_revision_permission_and_request_id_validation(client, image_provider):
    headers, path = await dream(client)
    other, other_path = await dream(client)
    value = body()
    assert (await client.post(path+'/visuals', headers=other, json=value)).status_code == 404
    assert (await client.post(path+'/visuals', headers=headers, json=value | {'scene': ' '})).status_code == 400
    assert (await client.post(path+'/visuals', headers=headers, json=value | {'scene': 'x'*4001})).status_code == 413
    assert (await client.post(path+'/visuals', headers=headers, json=value | {'base_revision': 2})).status_code == 409
    assert (await client.post(path+'/visuals', headers=headers, json=value)).status_code == 202
    assert (await client.post(path+'/visuals', headers=headers, json=value | {'scene': 'different'})).status_code == 409
    assert (await client.post(other_path+'/visuals', headers=other, json=value)).status_code == 404
    assert (await client.get(path+'/visuals', headers=other)).status_code == 404
    assert (await client.delete(path+'/visuals/'+value['request_id'], headers=other)).status_code == 404
    await client.put(path+'/permissions', headers=headers, json={'visuals': False})
    assert (await client.post(path+'/visuals', headers=headers, json=body())).status_code == 403
    assert not await tasks.run_once() and not image_provider


@pytest.mark.parametrize('action', ['permission', 'image', 'dream', 'journal'])
async def test_inflight_revocation_or_deletion_never_saves_image(client, monkeypatch, action):
    headers, path = await dream(client)
    value = body()
    await client.post(path+'/visuals', headers=headers, json=value)
    async def generate(*_):
        if action == 'permission':
            await client.put(path+'/permissions', headers=headers, json={'visuals': False})
        else:
            target = '/v1/me' if action == 'journal' else path if action == 'dream' else path+'/visuals/'+value['request_id']
            assert (await client.delete(target, headers=headers)).status_code == 204
        return PNG, 'image/png'
    monkeypatch.setattr(providers, 'generate_image', generate)
    monkeypatch.setattr(tasks, 'handlers', {'generate_image': visuals.generate})
    assert await tasks.run_once()
    assert not await db.rwdb.execute_fetchall('SELECT 1 FROM dream_visuals WHERE content IS NOT NULL')


async def test_snapshot_survives_text_edit_and_new_request_creates_new_image(client, image_provider):
    headers, path = await dream(client)
    value = body()
    await client.post(path+'/visuals', headers=headers, json=value)
    assert (await client.put(path, headers=headers, json={'base_revision': 1, 'text': 'A different scene.', 'dream_date': '2026-12-02'})).status_code == 200
    assert await tasks.run_once()
    result = (await client.get(path+'/visuals', headers=headers)).json()['visuals'][0]
    assert result['source_revision'] == 1 and result['scene'] == value['scene']
    assert image_provider[0][0] == value['scene']
    await client.post(path+'/visuals', headers=headers, json=body() | {'base_revision': 2})
    assert await tasks.run_once()
    assert len((await client.get(path+'/visuals', headers=headers)).json()['visuals']) == 2


async def test_interrupted_generation_requires_explicit_retry(client, image_provider):
    headers, path = await dream(client)
    result = (await client.post(path+'/visuals', headers=headers, json=body())).json()['visuals'][0]
    task_id = result['task']['id']
    await db.rwdb.execute("UPDATE tasks SET status='running',provider_op_id='sent',attempts=1 WHERE id=?", (task_id,))
    await tasks.restart()
    assert not await tasks.run_once()
    result = (await client.get(path+'/visuals', headers=headers)).json()['visuals'][0]
    assert result['task']['error_code'] == 'generation_uncertain'
    assert (await client.post('/v1/tasks/'+task_id+'/retry', headers=headers)).status_code == 200
    assert await tasks.run_once() and len(image_provider) == 1


async def test_provider_failure_does_not_automatically_regenerate(client, monkeypatch):
    headers, path = await dream(client)
    await client.post(path+'/visuals', headers=headers, json=body())
    async def generate(*_):
        raise providers.ProviderError('provider_config', True)
    monkeypatch.setattr(providers, 'generate_image', generate)
    monkeypatch.setattr(tasks, 'handlers', {'generate_image': visuals.generate})
    assert await tasks.run_once()
    await tasks.restart()
    assert not await tasks.run_once()
    assert (await client.get(path+'/visuals', headers=headers)).json()['visuals'][0]['task']['status'] == 'failed'


async def test_image_cap_is_charged_once_and_checked_at_execution(client, image_provider, monkeypatch):
    headers, path = await dream(client)
    monkeypatch.setitem(config.CAPS, 'image', 1)
    await client.post(path+'/visuals', headers=headers, json=body())
    await client.post(path+'/visuals', headers=headers, json=body())
    assert await tasks.run_once() and await tasks.run_once()
    assert len(image_provider) == 1
    assert (await client.post(path+'/visuals', headers=headers, json=body())).status_code == 429
    usage = (await client.get('/v1/me', headers=headers)).json()['usage']
    assert next(row['used'] for row in usage if row['kind'] == 'image') == 1


async def test_provider_image_payload_and_decode(monkeypatch):
    monkeypatch.setenv('VERTEX_PROJECT', 'test-project')
    monkeypatch.setenv('VERTEX_ACCESS_TOKEN', 'test-token')
    def respond(request):
        data = json.loads(request.content)
        assert request.headers['Authorization'] == 'Bearer test-token'
        assert data['contents'][0]['parts'][0]['text'] == 'A moonlit pond.'
        assert data['generationConfig']['responseModalities'] == ['TEXT', 'IMAGE']
        return httpx.Response(200, json={'candidates': [{'finishReason': 'STOP', 'content': {'parts': [{'inlineData': {'mimeType': 'image/png', 'data': base64.b64encode(PNG).decode()}}]}}]})
    async with httpx.AsyncClient(transport=httpx.MockTransport(respond)) as provider:
        monkeypatch.setattr(providers, 'client', provider)
        assert await providers.generate_image('A moonlit pond.', 'test-model', 'global') == (PNG, 'image/png')


@pytest.mark.parametrize('response', [{'promptFeedback': {'blockReason': 'SAFETY'}}, {'candidates': []}, {'candidates': [{'content': {'parts': [{'text': 'No image'}]}}]}])
async def test_provider_blocked_or_missing_image_is_not_success(monkeypatch, response):
    monkeypatch.setenv('VERTEX_PROJECT', 'test-project')
    monkeypatch.setenv('VERTEX_ACCESS_TOKEN', 'test-token')
    async with httpx.AsyncClient(transport=httpx.MockTransport(lambda _: httpx.Response(200, json=response))) as provider:
        monkeypatch.setattr(providers, 'client', provider)
        with pytest.raises(providers.ProviderError) as failure:
            await providers.generate_image('A scene.', 'test-model', 'global')
        assert not failure.value.temporary


async def test_upgrade_from_10_preserves_dream_and_saved_visual(client, image_provider, tmp_path):
    headers, path = await dream(client)
    await client.post(path+'/visuals', headers=headers, json=body())
    assert await tasks.run_once()
    await db.rwdb.execute('PRAGMA user_version=10')
    await db.rwdb.close()
    await db.open_database(tmp_path/'dreamlog.db')
    assert (await db.rwdb.execute_fetchall('PRAGMA user_version'))[0][0] == config.SCHEMA_VERSION
    assert (await client.get(path, headers=headers)).status_code == 200
    assert (await client.get(path+'/visuals', headers=headers)).json()['visuals'][0]['ready']
    assert await db.rwdb.execute_fetchall("SELECT 1 FROM pragma_table_info('dreams') WHERE name='favorite_visual_id'")


async def test_favorite_saved_image_is_journal_thumbnail_without_regenerating(client, image_provider):
    headers, path = await dream(client)
    value = body()
    await client.post(path + '/visuals', headers=headers, json=value)
    assert await tasks.run_once()
    before = (await client.get(path, headers=headers)).json()['dream']
    charged = len(image_provider)
    chosen = await client.put(path + '/visuals/favorite', headers=headers, json={'visual_id': value['request_id']})
    assert chosen.status_code == 200
    stored = chosen.json()['dream']
    assert stored['favorite_visual_id'] == value['request_id']
    assert stored['text'] == before['text'] and stored['revision'] == before['revision']
    assert len(image_provider) == charged
    item = (await client.get('/v1/dreams', headers=headers)).json()['items'][0]
    assert item['favorite_visual_id'] == value['request_id']
    assert item['preview'] == before['text'][:200]
    assert (await client.get(path + '/visuals', headers=headers)).json()['favorite_visual_id'] == value['request_id']
    pending = body()
    await client.post(path + '/visuals', headers=headers, json=pending)
    assert (await client.put(path + '/visuals/favorite', headers=headers, json={'visual_id': pending['request_id']})).status_code == 404
    other, _ = await dream(client)
    assert (await client.put(path + '/visuals/favorite', headers=other, json={'visual_id': value['request_id']})).status_code == 404
    assert (await client.delete(path + '/visuals/' + value['request_id'], headers=headers)).status_code == 204
    assert (await client.get(path, headers=headers)).json()['dream']['favorite_visual_id'] is None
    dream_id = path.rsplit('/', 1)[-1]
    item = next(row for row in (await client.get('/v1/dreams', headers=headers)).json()['items'] if row['id'] == dream_id)
    assert item['favorite_visual_id'] is None
