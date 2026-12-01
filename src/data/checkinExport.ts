import type { Checkin } from '../types'
import { durationSeconds, findOverlappingCheckinIds } from '../utils.ts'

/**
 * 打卡记录导出成 CSV（Excel 直接打开）。
 *
 * 格式和 Windows 版 Core/Domain/CheckinExport.cs 逐字节一致，改这里必须同时改那边，
 * 两边的测试用的是同一组输入和期望输出：
 *
 * - UTF-8 带 BOM（否则 Excel 按 GBK 打开，中文乱码），CRLF 换行，RFC 4180 转义。
 * - 列：日期, 上班时间, 下班时间, 时长（小时）, 补卡, 时间重叠, 备注
 * - 时间是本地时区的 `yyyy-MM-dd HH:mm`（跨夜时下班日期自然不同）。
 * - 时长和“本月统计”同一条规则：没打下班卡的记录时长 0，备注写“未下班”。
 *   时长 = 整秒数 / 3600，保留两位小数。
 * - 时间重叠按全部打卡记录判断（和打卡历史里的标记一致），不只看导出的这个月。
 * - 按上班时间升序；最后一行“合计”：已完成记录的总时长、天数。
 */

export const CHECKIN_CSV_HEADER = ['日期', '上班时间', '下班时间', '时长（小时）', '补卡', '时间重叠', '备注']

/** month 为 'YYYY-MM' 时只导出这个月（按打卡记录的 date），null 导出全部。 */
export function checkinsToCsv(allLiveCheckins: Checkin[], month: string | null): string {
  const overlapping = findOverlappingCheckinIds(allLiveCheckins)
  const selected = allLiveCheckins
    .filter((checkin) => month === null || checkin.date.startsWith(`${month}-`))
    .sort((a, b) => Date.parse(a.clockInAt) - Date.parse(b.clockInAt))

  let totalSeconds = 0
  const days = new Set<string>()
  const rows = selected.map((checkin) => {
    const done = checkin.clockOutAt !== null
    const seconds = done ? durationSeconds(checkin.clockInAt, checkin.clockOutAt) : 0
    if (done) {
      totalSeconds += seconds
      days.add(checkin.date)
    }
    return [
      checkin.date,
      localDateTime(checkin.clockInAt),
      checkin.clockOutAt ? localDateTime(checkin.clockOutAt) : '',
      hours(seconds),
      checkin.note === '补卡' ? '是' : '',
      overlapping.has(checkin.id) ? '是' : '',
      done ? '' : '未下班',
    ]
  })

  const lines = [CHECKIN_CSV_HEADER, ...rows, ['合计', '', '', hours(totalSeconds), '', '', `${days.size} 天`]]
  return `﻿${lines.map((line) => line.map(escapeCsv).join(',')).join('\r\n')}\r\n`
}

/** 有打卡记录的月份（新的在前），再加上当前月份，供选择导出范围。 */
export function exportMonths(allLiveCheckins: Checkin[], now: Date = new Date()): string[] {
  const months = new Set(allLiveCheckins.map((checkin) => checkin.date.slice(0, 7)))
  months.add(`${now.getFullYear()}-${`${now.getMonth() + 1}`.padStart(2, '0')}`)
  return [...months].sort().reverse()
}

export function checkinCsvFileName(month: string | null): string {
  return `打卡记录_${month ?? '全部'}.csv`
}

function hours(seconds: number): string {
  return (seconds / 3600).toFixed(2)
}

function localDateTime(iso: string): string {
  const date = new Date(iso)
  const pad = (value: number) => `${value}`.padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(date.getHours())}:${pad(date.getMinutes())}`
}

function escapeCsv(value: string): string {
  return /[",\r\n]/.test(value) ? `"${value.replaceAll('"', '""')}"` : value
}
