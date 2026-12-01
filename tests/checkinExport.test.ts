import assert from 'node:assert/strict'
import { test } from 'node:test'
import { checkinCsvFileName, checkinsToCsv, exportMonths } from '../src/data/checkinExport.ts'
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

test('可选月份：有记录的月份加上当前月份，新的在前', () => {
  assert.deepEqual(exportMonths(CHECKINS, new Date(2027, 0, 15)), ['2027-01', '2026-12', '2026-11'])
  assert.deepEqual(exportMonths([], new Date(2026, 11, 1)), ['2026-12'])
})

test('文件名', () => {
  assert.equal(checkinCsvFileName('2026-11'), '打卡记录_2026-11.csv')
  assert.equal(checkinCsvFileName(null), '打卡记录_全部.csv')
})
