import { describe, expect, test } from 'bun:test'
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
// @ts-ignore
import { planUpdates, updateProject } from '../cli/update.mjs'

const pkg = { dependencies: { a: '^1.0.0', b: '~2.1.0', c: 'workspace:*', d: '^3.0.0' }, devDependencies: { e: '1.0.0' } }

describe('update', () => {
  test('plans minor vs major, skips non-semver and current', () => {
    const plan = planUpdates(pkg, { a: '1.4.0', b: '3.0.0', c: '9.0.0', d: '3.0.0', e: '1.0.1' })
    expect(plan.map((c: any) => [c.name, c.to, c.major])).toEqual([['a', '^1.4.0', false], ['b', '~3.0.0', true], ['e', '1.0.1', false]])
  })

  test('keeps passing majors, reverts failing ones', async () => {
    const root = mkdtempSync(join(tmpdir(), 'sb-update-'))
    writeFileSync(join(root, 'package.json'), JSON.stringify(pkg))
    const run = (cmd: string) => { if (cmd === 'check' && JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).dependencies.b === '~3.0.0') throw new Error('broken') }
    const out = await updateProject(root, { check: 'check', run, log: () => {}, latest: { a: '1.4.0', b: '3.0.0' } })
    expect(out.updated.map((c: any) => c.name)).toEqual(['a'])
    expect(out.held.map((c: any) => c.name)).toEqual(['b'])
    expect(JSON.parse(readFileSync(join(root, 'package.json'), 'utf8')).dependencies).toMatchObject({ a: '^1.4.0', b: '~2.1.0' })
  })
})
