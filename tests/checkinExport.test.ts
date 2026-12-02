import assert from 'node:assert/strict'
import { test } from 'node:test'
import {
  checkinCsvFileName,
  checkinPeriod,
  checkinPeriodLabel,
  checkinsToCsv,
  checkinYears,
  filterCheckinsByPeriod,
} from '../src/data/checkinExport.ts'
import type { Checkin } from '../src/types.ts'

// 和 Windows 版 tests/.../CheckinExportTests.cs 用同一组数据、同一份期望输出。
// 时间用本地时间构造，期望值也是本地时间，所以和运行机器的时区无关。
function local(y: number, mo: number, d: number, h: number, mi: number, sec = 0): string {
  return new Date(y, mo - 1, d, h, mi, sec).toISOString()
}

function checkin(id: string, date: string, clockInAt: string, clockOutAt: string | null, note = ''): Checkin {
  return { id, date, clockInAt, clockOutAt, note, updatedAt: clockInAt, deletedAt: null }
}

// c 没打下班卡，按现有规则视为延伸到无穷远，所以和之后的 d、e 都算时间重叠（打卡历史里也是这样标的）
const CHECKINS: Checkin[] = [
  checkin('e', '2026-12-01', local(2026, 12, 1, 9, 0), local(2026, 12, 1, 17, 0)),
  checkin('c', '2026-11-10', local(2026, 11, 10, 9, 0), null),
  checkin('a', '2026-11-03', local(2026, 11, 3, 9, 0), local(2026, 11, 3, 18, 30)),
  checkin('b', '2026-11-04', local(2026, 11, 4, 22, 0), local(2026, 11, 5, 2, 15), '补卡'),
  checkin('d', '2026-11-10', local(2026, 11, 10, 8, 0), local(2026, 11, 10, 10, 0)),
  // 7 分 30 秒 = 0.125 小时，正好是舍入的中间值：两边都要进位成 0.13
  checkin('f', '2026-11-20', local(2026, 11, 20, 12, 0), local(2026, 11, 20, 12, 7, 30)),
]

const HEADER = '﻿日期,上班时间,下班时间,时长（小时）,补卡,时间重叠,备注\r\n'
const NOVEMBER =
  '2026-11-03,2026-11-03 09:00,2026-11-03 18:30,9.50,,,\r\n' +
  '2026-11-04,2026-11-04 22:00,2026-11-05 02:15,4.25,是,,\r\n' +
  '2026-11-10,2026-11-10 08:00,2026-11-10 10:00,2.00,,是,\r\n' +
  '2026-11-10,2026-11-10 09:00,,0.00,,是,未下班\r\n' +
  '2026-11-20,2026-11-20 12:00,2026-11-20 12:07,0.13,,是,\r\n'

test('导出单月：按上班时间排序，未下班记 0，补卡和重叠打标记，最后一行合计', () => {
  assert.equal(checkinsToCsv(CHECKINS, '2026-11'), HEADER + NOVEMBER + '合计,,,15.88,,,4 天\r\n')
})

test('导出全部', () => {
  assert.equal(
    checkinsToCsv(CHECKINS, null),
    HEADER + NOVEMBER + '2026-12-01,2026-12-01 09:00,2026-12-01 17:00,8.00,,是,\r\n' + '合计,,,23.88,,,5 天\r\n',
  )
})

test('没有记录的月份只有表头和合计', () => {
  assert.equal(checkinsToCsv(CHECKINS, '2026-10'), HEADER + '合计,,,0.00,,,0 天\r\n')
})

test('导出某一年：等于该年所有月份', () => {
  assert.equal(
    checkinsToCsv(CHECKINS, '2026'),
    HEADER + NOVEMBER + '2026-12-01,2026-12-01 09:00,2026-12-01 17:00,8.00,,是,\r\n' + '合计,,,23.88,,,5 天\r\n',
  )
  assert.equal(checkinsToCsv(CHECKINS, '2025'), HEADER + '合计,,,0.00,,,0 天\r\n')
})

test('年份 + 月份合成范围，并按范围筛选列表', () => {
  assert.equal(checkinPeriod('', ''), null)
  assert.equal(checkinPeriod('', '11'), null)
  assert.equal(checkinPeriod('2026', ''), '2026')
  assert.equal(checkinPeriod('2026', '3'), '2026-03')
  assert.equal(checkinPeriod('2026', '11'), '2026-11')
  assert.deepEqual(filterCheckinsByPeriod(CHECKINS, '2026-11').map((c) => c.id).sort(), ['a', 'b', 'c', 'd', 'f'])
  assert.deepEqual(filterCheckinsByPeriod(CHECKINS, '2026-12').map((c) => c.id), ['e'])
  assert.equal(filterCheckinsByPeriod(CHECKINS, '2026').length, 6)
  assert.equal(filterCheckinsByPeriod(CHECKINS, null).length, 6)
})

test('可选年份：有记录的年份加上今年，新的在前', () => {
  assert.deepEqual(checkinYears(CHECKINS, new Date(2027, 0, 15)), ['2027', '2026'])
  assert.deepEqual(checkinYears([], new Date(2026, 11, 1)), ['2026'])
})

test('文件名和范围说明', () => {
  assert.equal(checkinCsvFileName('2026-11'), '打卡记录_2026-11.csv')
  assert.equal(checkinCsvFileName('2026'), '打卡记录_2026.csv')
  assert.equal(checkinCsvFileName(null), '打卡记录_全部.csv')
  assert.equal(checkinPeriodLabel('2026-03'), '2026 年 3 月')
  assert.equal(checkinPeriodLabel('2026'), '2026 年')
  assert.equal(checkinPeriodLabel(null), '全部')
})
