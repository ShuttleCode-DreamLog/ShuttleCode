import os

import msgspec
from starlette.responses import Response
import config
import db
import dreams
import providers
import records
import tasks
from web import RequestError, check_id, json_response, read_body, resolve_user


class GenerateBody(msgspec.Struct):
    request_id: str
    scene: str
    base_revision: int


class FavoriteBody(msgspec.Struct):
    visual_id: str


async def owned(connection, identity, dream_id):
    rows = await connection.execute_fetchall('SELECT * FROM dreams WHERE id=? AND user_id=?', (dream_id, identity))
    if not rows:
        raise RequestError(404, 'not_found', 'Dream not found.')
    return rows[0]


async def values(connection, identity, dream_id):
    favorite = (await connection.execute_fetchall('SELECT favorite_visual_id FROM dreams WHERE id=? AND user_id=?', (dream_id, identity)))[0]['favorite_visual_id']
    rows = await connection.execute_fetchall('SELECT id,scene,source_revision,model,created_at,content IS NOT NULL AS ready FROM dream_visuals WHERE user_id=? AND dream_id=? ORDER BY created_at DESC,rowid DESC', (identity, dream_id))
    result = []
    for row in rows:
        work = await connection.execute_fetchall("SELECT * FROM tasks WHERE user_id=? AND dream_id=? AND type='generate_image' AND subject_id=?", (identity, dream_id, row['id']))
        result.append(dict(row) | {'ready': bool(row['ready']), 'creative_interpretation': True, 'task': tasks.task_value(work[0]) if work else None})
    return {'visuals': result, 'favorite_visual_id': favorite}


async def list_visuals(request):
    identity, dream_id = await resolve_user(request), check_id(request.path_params['dream_id'])
    async with db.tx() as connection:
        await owned(connection, identity, dream_id)
        result = await values(connection, identity, dream_id)
    return json_response(result)


async def create_visual(request):
    identity, dream_id = await resolve_user(request), check_id(request.path_params['dream_id'])
    body = await read_body(request, GenerateBody)
    visual_id, scene = check_id(body.request_id), body.scene.strip()
    if not scene or body.base_revision < 1:
        raise RequestError(400, 'invalid_request', 'Describe a scene from this saved dream.')
    if len(scene) > config.LIMITS['max_scene_chars']:
        raise RequestError(413, 'too_large', 'Scene must be at most 4000 characters.')
    async with db.tx() as connection:
        dream = await owned(connection, identity, dream_id)
        previous = await connection.execute_fetchall('SELECT * FROM dream_visuals WHERE id=?', (visual_id,))
        if previous:
            old = previous[0]
            if (old['user_id'], old['dream_id']) != (identity, dream_id):
                raise RequestError(404, 'not_found', 'Image not found.')
            if (old['scene'], old['source_revision']) != (scene, body.base_revision):
                raise RequestError(409, 'invalid_state', 'This request already describes a different scene.')
            return json_response(await values(connection, identity, dream_id))
        if await connection.execute_fetchall('SELECT 1 FROM tasks WHERE request_key=?', (f'generate_image:{visual_id}',)):
            raise RequestError(409, 'invalid_state', 'This image request was deleted. Start a new request.')
        if not dream['allow_visuals']:
            raise RequestError(403, 'not_permitted', 'Image generation is off for this dream.')
        if dream['revision'] != body.base_revision:
            raise RequestError(409, 'invalid_state', 'The dream changed. Reload it before generating an image.')
        if not dream['text']:
            raise RequestError(409, 'invalid_state', 'Save the dream text first.')
        if reached := await records.limit_reached(connection, identity, 'image', records.utc_day()):
            raise RequestError(429, reached, tasks.LIMIT_MESSAGES[reached])
        model, location = os.environ.get('IMAGE_MODEL', 'gemini-3.1-flash-image'), os.environ.get('IMAGE_LOCATION', 'global')
        await connection.execute('INSERT INTO dream_visuals(id,user_id,dream_id,scene,source_revision,model,location,created_at) VALUES(?,?,?,?,?,?,?,?)',
                                 (visual_id, identity, dream_id, scene, body.base_revision, model, location, config.now()))
        await tasks.schedule(connection, 'generate_image', f'generate_image:{visual_id}', identity, dream_id, visual_id, body.base_revision)
        result = await values(connection, identity, dream_id)
    tasks.wake.set()
    return json_response(result, 202)


async def get_visual(request):
    identity = await resolve_user(request)
    dream_id, visual_id = [check_id(request.path_params[key]) for key in ('dream_id', 'visual_id')]
    rows = await db.rwdb.execute_fetchall('SELECT content,content_type FROM dream_visuals WHERE id=? AND dream_id=? AND user_id=? AND content IS NOT NULL', (visual_id, dream_id, identity))
    if not rows:
        raise RequestError(404, 'not_found', 'Image not found.')
    return Response(rows[0]['content'], media_type=rows[0]['content_type'], headers={'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff'})


async def delete_visual(request):
    identity = await resolve_user(request)
    dream_id, visual_id = [check_id(request.path_params[key]) for key in ('dream_id', 'visual_id')]
    async with db.tx() as connection:
        cursor = await connection.execute('DELETE FROM dream_visuals WHERE id=? AND dream_id=? AND user_id=?', (visual_id, dream_id, identity))
        if not cursor.rowcount:
            raise RequestError(404, 'not_found', 'Image not found.')
        await connection.execute('UPDATE dreams SET favorite_visual_id=NULL WHERE user_id=? AND id=? AND favorite_visual_id=?', (identity, dream_id, visual_id))
        await connection.execute("UPDATE tasks SET status='canceled',updated_at=? WHERE subject_id=? AND user_id=? AND type='generate_image'", (config.now(), visual_id, identity))
    for changed in tasks.listeners.get(identity, ()):
        changed.set()
    return Response(status_code=204)


async def save_favorite(request):
    identity, dream_id = await resolve_user(request), check_id(request.path_params['dream_id'])
    visual_id = check_id((await read_body(request, FavoriteBody)).visual_id)
    async with db.tx() as connection:
        dream = await owned(connection, identity, dream_id)
        if not await connection.execute_fetchall('SELECT 1 FROM dream_visuals WHERE id=? AND dream_id=? AND user_id=? AND content IS NOT NULL', (visual_id, dream_id, identity)):
            raise RequestError(404, 'not_found', 'Image not found.')
        if dream['favorite_visual_id'] != visual_id:
            await connection.execute('UPDATE dreams SET favorite_visual_id=? WHERE id=? AND user_id=?', (visual_id, dream_id, identity))
        value = await dreams.dream_body(await owned(connection, identity, dream_id))
    return json_response({'dream': value})


async def eligible(connection, task):
    rows = await connection.execute_fetchall('SELECT v.* FROM dream_visuals v JOIN dreams d ON d.id=v.dream_id WHERE v.id=? AND v.dream_id=? AND v.user_id=? AND d.allow_visuals=1', (task['subject_id'], task['dream_id'], task['user_id']))
    return rows[0] if rows else None


async def generate(task):
    async with db.tx() as connection:
        visual = await eligible(connection, task)
        if visual is None:
            return tasks.Obsolete()
        if visual['content'] is not None:
            await tasks.complete(connection, task)
            return tasks.Done()
        if task['provider_op_id']:
            return tasks.Failed('generation_uncertain', False)
    if reached := await records.charge(task['user_id'], 'image'):
        return tasks.Failed(reached, False)
    async with db.tx() as connection:
        if not await tasks.claimed(connection, task) or await eligible(connection, task) is None:
            return tasks.Obsolete()
        # A persisted marker prevents restart/storage failures from automatically buying another image.
        await connection.execute("UPDATE tasks SET provider_op_id='sent' WHERE id=?", (task['id'],))
    try:
        content, mime = await providers.generate_image(visual['scene'], visual['model'], visual['location'])
    except providers.ProviderError as error:
        return tasks.Failed(error.category, False)
    async with db.tx() as connection:
        if not await tasks.claimed(connection, task) or await eligible(connection, task) is None:
            return tasks.Obsolete()
        await connection.execute('UPDATE dream_visuals SET content=?,content_type=? WHERE id=?', (content, mime, visual['id']))
        await tasks.complete(connection, task)
    return tasks.Done()


tasks.handlers['generate_image'] = generate
