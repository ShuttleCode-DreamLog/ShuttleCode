import json
import os

import pytest
import analysis
import config
import db
import patterns
import providers
import records
import tasks
from test_analysis import BASE, TEXT, analyze_task, clock, gemini, journal, organized, section, stored
from test_foundation import client


async def vector(user, dream_id, axis=0, revision=1, model=None):
    values = [0.0] * config.EMBEDDING_DIMENSIONS
    values[axis] = 1.0
    await db.rwdb.execute('INSERT INTO dream_vectors(dream_id,user_id,dream_revision,embedding,model,dimensions,updated_at) VALUES(?,?,?,vector_as_f32(?),?,?,?)',
                         (dream_id, user, revision, json.dumps(values), model or os.environ['EMBEDDING_MODEL'], len(values), config.now()))


async def current(dream_id):
    return (await db.rwdb.execute_fetchall('SELECT * FROM dreams WHERE id=?', (dream_id,)))[0]


async def pair(client):
    headers, user, dream_id = await journal(client)
    await organized(user, dream_id)
    await vector(user, dream_id)
    _, _, earlier = await journal(client, headers=headers, dream_date='2026-10-01', text='I missed a ferry. The orange ticket dissolved in my hand.')
    await organized(user, earlier, summary='A missed ferry.', tags=())
    await vector(user, earlier)
    return headers, user, dream_id, earlier


async def test_recall_filters_ownership_permissions_dates_and_vector_versions(client, clock, monkeypatch):
    headers, user, dream_id, earlier = await pair(client)
    for label, fields, revision, model in [
        ('private', {'permissions': {'history': False}}, 1, None),
        ('same-day', {'dream_date': '2026-10-10'}, 1, None),
        ('future', {'dream_date': '2026-10-11'}, 1, None),
        ('stale', {}, 0, None), ('wrong-model', {}, 1, 'old-model')]:
        _, _, other = await journal(client, headers=headers, text=label, **({'dream_date': '2026-10-01'} | fields))
        await vector(user, other, revision=revision, model=model)
    _, stranger, other = await journal(client, dream_date='2026-10-01')
    await vector(stranger, other)
    await client.put(f'/v1/dreams/{earlier}/permissions', headers=headers, json={'patterns': False})
    assert [row['id'] for row in await analysis.related_candidates(await current(dream_id))] == [earlier]
    monkeypatch.setattr(config, 'MAX_RELATED_CANDIDATES', 1)
    _, _, farther = await journal(client, headers=headers, dream_date='2026-09-01')
    await vector(user, farther, axis=1)
    assert [row['id'] for row in await analysis.related_candidates(await current(dream_id))] == [earlier]
    await client.put('/v1/me', headers=headers, json={'use_history': False})
    assert await analysis.related_candidates(await current(dream_id)) == []


async def test_summary_selection_full_text_sources_and_exclusion(client, clock, gemini):
    headers, user, dream_id, earlier = await pair(client)
    gemini.answers.extend([{'selected': ['C1']}, {'sections': BASE + [section('related_dreams', 'Both departures slip away.', ['DREAM', 'D1'])]}])
    assert await tasks.run_once()
    assert (await analyze_task(dream_id))['status'] == 'completed'
    selection, generation = gemini.calls
    assert selection['name'] == 'related_dreams'
    assert 'A missed ferry.' in selection['content'] and 'orange ticket' not in selection['content']
    assert 'orange ticket' in generation['content'] and 'D1' in generation['content']
    result = (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']
    assert result['sections'][-1]['kind'] == 'related_dreams'
    historical = [entry for entry in result['context'] if entry['label'] == 'D1']
    assert len(historical) == 1 and historical[0]['source_id'] == earlier and historical[0]['cut_to'] is None
    await client.put('/v1/me', headers=headers, json={'use_history': False})
    assert all(s['kind'] != 'related_dreams' for s in (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']['sections'])
    await client.put('/v1/me', headers=headers, json={'use_history': True})
    await client.put(f'/v1/dreams/{earlier}/permissions', headers=headers, json={'history': False})
    result = (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']
    assert result['status'] == 'outdated' and all(s['kind'] != 'related_dreams' for s in result['sections'])
    assert all(entry['label'] != 'D1' for entry in result['context'])


@pytest.mark.parametrize('selected', [[], ['C99'], ['C1', 'C1']])
async def test_empty_or_invalid_selection_never_sends_history(client, clock, gemini, selected):
    _, _, dream_id, _ = await pair(client)
    gemini.answers.extend([{'selected': selected}, {'sections': BASE + [section('related_dreams', 'Invented history.', ['DREAM'])]}])
    assert await tasks.run_once()
    assert 'EARLIER DREAMS' not in gemini.calls[-1]['content']
    assert [s['kind'] for s in (await stored(dream_id))[0]['content']['sections']] == list(analysis.KINDS)


async def test_history_budget_skips_whole_dream_instead_of_truncating(client, clock, gemini, monkeypatch):
    _, _, dream_id, _ = await pair(client)
    monkeypatch.setattr(config, 'MAX_HISTORY_BYTES', 1)
    gemini.answers.extend([{'selected': ['C1']}, {'sections': BASE}])
    assert await tasks.run_once()
    assert 'EARLIER DREAMS' not in gemini.calls[-1]['content']
    assert (await analyze_task(dream_id))['status'] == 'completed'


@pytest.mark.parametrize('change', ['history', 'permission', 'edit', 'delete'])
async def test_changes_during_selection_prevent_sending_originals(client, clock, gemini, change):
    headers, _, dream_id, earlier = await pair(client)
    async def choose():
        if change == 'history':
            await client.put('/v1/me', headers=headers, json={'use_history': False})
        elif change == 'permission':
            await client.put(f'/v1/dreams/{earlier}/permissions', headers=headers, json={'history': False})
        elif change == 'edit':
            await client.put(f'/v1/dreams/{earlier}', headers=headers, json={'base_revision': 1, 'text': 'A changed dream.', 'dream_date': '2026-10-01', 'source': 'text'})
        else:
            await client.delete(f'/v1/dreams/{earlier}', headers=headers)
        return {'selected': ['C1']}
    gemini.answers.append(choose)
    assert await tasks.run_once()
    assert len(gemini.calls) == 1 and not await stored(dream_id)
    assert (await analyze_task(dream_id))['error_code'] == 'context_changed'


async def test_permission_change_during_generation_discards_result(client, clock, gemini):
    headers, _, dream_id, earlier = await pair(client)
    async def answer():
        await client.put(f'/v1/dreams/{earlier}/permissions', headers=headers, json={'history': False})
        return {'sections': BASE + [section('related_dreams', citations=['DREAM', 'D1'])]}
    gemini.answers.extend([{'selected': ['C1']}, answer])
    assert await tasks.run_once()
    assert not await stored(dream_id) and (await analyze_task(dream_id))['error_code'] == 'context_changed'


def test_related_section_requires_real_history_citations():
    labels = ['DREAM', 'D1']
    for citations in (['DREAM'], ['D1'], ['DREAM', 'D99']):
        kept, failed = analysis.checked_sections([analysis.Section('related_dreams', 'A comparison.', citations)], labels)
        assert not kept and 'related_dreams' in failed
    kept, failed = analysis.checked_sections([analysis.Section('dream_replay', 'Historical claim.', ['DREAM', 'D1'])], labels)
    assert not kept and 'dream_replay' in failed


async def test_history_index_does_not_require_patterns_or_create_occurrences(client, clock, monkeypatch):
    headers, user, dream_id = await journal(client, permissions={'patterns': False, 'analysis': False, 'history': True})
    calls = []
    async def embed(texts):
        calls.extend(texts)
        return [[1.0] + [0.0] * (config.EMBEDDING_DIMENSIONS - 1) for _ in texts]
    monkeypatch.setattr(providers, 'embed', embed)
    monkeypatch.setattr(tasks, 'handlers', {'index_dream': patterns.index_dream})
    assert await tasks.run_once()
    assert calls == [TEXT]
    assert await db.rwdb.execute_fetchall('SELECT 1 FROM dream_vectors WHERE dream_id=?', (dream_id,))
    assert not await db.rwdb.execute_fetchall('SELECT 1 FROM occurrences WHERE dream_id=?', (dream_id,))
    assert not await db.rwdb.execute_fetchall("SELECT 1 FROM tasks WHERE dream_id=? AND type='match_patterns'", (dream_id,))


async def test_vector_unavailable_falls_back_without_selector(client, clock, gemini, monkeypatch):
    _, _, dream_id, _ = await pair(client)
    monkeypatch.setattr(db, 'vectors', False)
    gemini.answers.append({'sections': BASE})
    assert await tasks.run_once()
    assert len(gemini.calls) == 1 and gemini.calls[0]['name'] == 'analysis'
    assert (await analyze_task(dream_id))['status'] == 'completed'


async def test_selector_failure_and_history_off_do_not_block_analysis(client, clock, gemini):
    headers, _, dream_id, _ = await pair(client)
    gemini.answers.extend([providers.ProviderError('network', True), {'sections': BASE}])
    assert await tasks.run_once()
    assert 'EARLIER DREAMS' not in gemini.calls[-1]['content']
    assert (await analyze_task(dream_id))['status'] == 'completed'
    await client.put('/v1/me', headers=headers, json={'use_history': False})
    _, _, fresh = await journal(client, headers=headers)
    await organized(headers['Authorization'][7:], fresh)
    await db.rwdb.execute("UPDATE tasks SET status='completed' WHERE dream_id<>?", (fresh,))
    gemini.calls.clear()
    gemini.answers.append({'sections': BASE})
    assert await tasks.run_once()
    assert len(gemini.calls) == 1 and gemini.calls[0]['name'] == 'analysis'


async def test_query_embedding_and_labeled_excerpt_fallback(client, clock, gemini, monkeypatch):
    headers, user, dream_id = await journal(client)
    await organized(user, dream_id)
    _, _, earlier = await journal(client, headers=headers, dream_date='2026-10-01', text='A ferry leaves before I reach it.')
    await vector(user, earlier)
    embedded = []
    async def embed(texts, timeout):
        embedded.extend(texts)
        return [[1.0] + [0.0] * (config.EMBEDDING_DIMENSIONS - 1)]
    monkeypatch.setattr(providers, 'embed', embed)
    gemini.answers.extend([{'selected': ['C1']}, {'sections': BASE}])
    assert await tasks.run_once()
    assert embedded == [TEXT]
    card = json.loads(gemini.calls[0]['content'])['candidates'][0]
    assert card['excerpt'] == 'A ferry leaves before I reach it.' and 'summary' not in card
    assert (await analyze_task(dream_id))['status'] == 'completed'


async def test_enabling_patterns_after_history_index_builds_tag_index(client, clock, monkeypatch):
    headers, user, dream_id = await journal(client, permissions={'patterns': False})
    await organized(user, dream_id)
    async def embed(texts):
        return [[1.0] + [0.0] * (config.EMBEDDING_DIMENSIONS - 1) for _ in texts]
    monkeypatch.setattr(providers, 'embed', embed)
    monkeypatch.setattr(tasks, 'handlers', {'index_dream': patterns.index_dream})
    assert await tasks.run_once()
    assert not await db.rwdb.execute_fetchall('SELECT 1 FROM occurrences WHERE dream_id=?', (dream_id,))
    await client.put(f'/v1/dreams/{dream_id}/permissions', headers=headers, json={'patterns': True})
    assert await tasks.run_once()
    assert await db.rwdb.execute_fetchall('SELECT 1 FROM occurrences WHERE dream_id=?', (dream_id,))


@pytest.mark.parametrize('kind', ['symbols', 'waking_life'])
async def test_history_can_support_interpretation_without_related_section(client, clock, gemini, kind):
    headers, _, dream_id, earlier = await pair(client)
    sections = [section(s['kind'], 'The ferry and train both depart before you arrive.' if s['kind'] == kind else s['text'],
                        ['DREAM', 'D1'] if s['kind'] == kind else s['citations']) for s in BASE]
    gemini.answers.extend([{'selected': ['C1']}, {'sections': sections}])
    assert await tasks.run_once()
    result = (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']
    assert result['instruction_version'] == 'analyze-4'
    assert [s['kind'] for s in result['sections']] == list(analysis.KINDS)
    assert next(s for s in result['sections'] if s['kind'] == kind)['citations'] == ['DREAM', 'D1']
    await client.put('/v1/me', headers=headers, json={'use_history': False})
    hidden = (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']
    assert kind not in [s['kind'] for s in hidden['sections']]
    await client.put('/v1/me', headers=headers, json={'use_history': True})
    await client.put(f'/v1/dreams/{earlier}/permissions', headers=headers, json={'history': False})
    excluded = (await client.get(f'/v1/dreams/{dream_id}/analysis', headers=headers)).json()['analysis']
    assert kind not in [s['kind'] for s in excluded['sections']]


@pytest.mark.parametrize('kind', ['dream_replay', 'emotional_undercurrent', 'symbols', 'waking_life'])
def test_expanded_history_still_rejects_unsupported_or_unanchored_citations(kind):
    for citations in (['DREAM', 'D99'], ['D1']):
        kept, failed = analysis.checked_sections([analysis.Section(kind, 'A comparison.', citations)], ['DREAM', 'D1'])
        assert not kept and kind in failed
    if kind in ('dream_replay', 'emotional_undercurrent'):
        kept, failed = analysis.checked_sections([analysis.Section(kind, 'A comparison.', ['DREAM', 'D1'])], ['DREAM', 'D1'])
        assert not kept and kind in failed
