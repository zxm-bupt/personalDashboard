import { useEffect, useMemo, useState } from 'react'
import { PomodoroTimer } from '../components/PomodoroTimer'
import {
  checkinCsvFileName,
  checkinPeriod,
  checkinPeriodLabel,
  checkinsToCsv,
  checkinYears,
  filterCheckinsByPeriod,
} from '../data/checkinExport'
import { saveExportFile } from '../lib/tauri'
import type { PomodoroController } from '../hooks/usePomodoro'
import type { Checkin, Task, TimeEntry } from '../types'
import {
  durationSeconds,
  formatDuration,
  formatTime,
  sortTimeEntries,
  summarizeCheckins,
  findOverlappingCheckinIds,
  summarizeCompletedCheckins,
  toDateKey,
} from '../utils'

interface TimePageProps {
  tasks: Task[]
  timeEntries: TimeEntry[]
  checkins: Checkin[]
  activeTimer: TimeEntry | null
  pomodoro: PomodoroController
  onClockIn: () => void
  onClockOut: () => void
  onStopTimer: () => void
  onNewCheckin: () => void
  onEditCheckin: (checkin: Checkin) => void
  onDeleteTimeEntry: (timeEntryId: string) => void
  onDeleteCheckin: (checkinId: string) => void
  onClearTimeEntries: () => void
  onClearCheckins: () => void
}

export function TimePage({
  tasks,
  timeEntries,
  checkins,
  activeTimer,
  pomodoro,
  onClockIn,
  onClockOut,
  onStopTimer,
  onNewCheckin,
  onEditCheckin,
  onDeleteTimeEntry,
  onDeleteCheckin,
  onClearTimeEntries,
  onClearCheckins,
}: TimePageProps) {
  const [now, setNow] = useState(() => Date.now())
  // 打卡历史按年 / 月筛选，导出也用同一个范围。默认本月；'' 表示不限
  const years = useMemo(() => checkinYears(checkins, new Date(now)), [checkins, now])
  const [historyYear, setHistoryYear] = useState(() => `${new Date().getFullYear()}`)
  const [historyMonth, setHistoryMonth] = useState(() => `${new Date().getMonth() + 1}`)
  const period = checkinPeriod(historyYear, historyMonth)
  const periodCheckins = useMemo(
    () =>
      // 拷贝一份再排序：period 为 null 时拿到的是 props 里的原数组，不能原地改
      [...filterCheckinsByPeriod(checkins, period)].sort(
        (a, b) => Date.parse(b.clockInAt) - Date.parse(a.clockInAt),
      ),
    [checkins, period],
  )
  const periodStats = useMemo(() => summarizeCompletedCheckins(periodCheckins), [periodCheckins])
  const [exportMessage, setExportMessage] = useState('')

  const exportCheckins = async () => {
    try {
      const saved = await saveExportFile(checkinCsvFileName(period), checkinsToCsv(checkins, period), {
        name: 'CSV 表格',
        extension: 'csv',
      })
      setExportMessage(saved ? `已导出${checkinPeriodLabel(period)}的打卡记录` : '')
    } catch (error) {
      setExportMessage(`导出失败：${error instanceof Error ? error.message : String(error)}`)
    }
  }

  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [])

  const taskMap = useMemo(
    () => new Map(tasks.map((task) => [task.id, task])),
    [tasks],
  )
  const sortedEntries = sortTimeEntries(timeEntries).slice(0, 30)
  const activeTask = activeTimer?.taskId ? taskMap.get(activeTimer.taskId) : null
  const activeTimerSeconds = activeTimer
    ? Math.max(0, Math.round((now - new Date(activeTimer.startedAt).getTime()) / 1000))
    : 0
  const today = toDateKey(new Date())
  const todayCheckins = checkins.filter((checkin) => checkin.date === today)
  // 每秒重新汇总，进行中的那段才能跟着 now 一起走
  const checkinSummary = summarizeCheckins(checkins, today)
  const overlappingCheckins = useMemo(() => findOverlappingCheckinIds(checkins), [checkins])
  const focusToday = timeEntries
    .filter((entry) => entry.type === 'focus' && toDateKey(entry.startedAt) === today)
    .reduce((total, entry) => total + durationSeconds(entry.startedAt, entry.endedAt), 0)
  const pomodoroToday = timeEntries.filter(
    (entry) =>
      entry.type === 'focus' &&
      entry.note === '番茄钟' &&
      toDateKey(entry.startedAt) === today,
  ).length

  const monthKey = today.slice(0, 7)
  // 本月统计是回顾性汇总：忘记打下班卡的那天不计入，避免用 now 兜底导致数字无限膨胀
  const monthCheckinsRaw = checkins.filter((checkin) => checkin.date.startsWith(monthKey))
  const { checkins: monthCheckins, totalSeconds: monthCheckinSeconds, days: monthCheckinDays } =
    summarizeCompletedCheckins(monthCheckinsRaw)
  const monthAverageSeconds =
    monthCheckinDays > 0 ? Math.round(monthCheckinSeconds / monthCheckinDays) : 0
  const monthLabel = new Intl.DateTimeFormat('zh-CN', {
    year: 'numeric',
    month: 'long',
  }).format(new Date())

  return (
    <div className="single-column">
      <section className="stats-grid">
        <div className="stat-card">
          <span>今日打卡</span>
          <strong>{todayCheckins.length} 次</strong>
          <small>
            {checkinSummary.status === 'working'
              ? `上班 ${formatTime(checkinSummary.firstClockInAt)}`
              : checkinSummary.status === 'finished'
                ? `已下班 · 共 ${formatDuration(checkinSummary.workedSeconds)}`
                : '当前未打卡'}
          </small>
        </div>
        <div className="stat-card accent">
          <span>今日专注</span>
          <strong>{formatDuration(focusToday)}</strong>
          <small>累计任务计时</small>
        </div>
        <div className="stat-card success">
          <span>今日番茄</span>
          <strong>{pomodoroToday} 个</strong>
          <small>完整完成的番茄钟</small>
        </div>
        <div className="stat-card success">
          <span>今日记录</span>
          <strong>{sortedEntries.filter((entry) => toDateKey(entry.startedAt) === today).length} 条</strong>
          <small>打卡和计时记录</small>
        </div>
      </section>

      <section className="panel monthly-panel">
        <div className="section-header compact">
          <div>
            <h2>本月打卡统计</h2>
            <p>{monthLabel} · 共 {monthCheckins.length} 条打卡记录</p>
          </div>
        </div>

        <div className="monthly-stats">
          <div>
            <span>累计时长</span>
            <strong>{formatDuration(monthCheckinSeconds)}</strong>
          </div>
          <div>
            <span>打卡天数</span>
            <strong>{monthCheckinDays} 天</strong>
          </div>
          <div>
            <span>平均每天</span>
            <strong>{formatDuration(monthAverageSeconds)}</strong>
          </div>
        </div>
      </section>

      <PomodoroTimer
        tasks={tasks}
        completedToday={pomodoroToday}
        hasOtherFocus={Boolean(activeTimer)}
        pomodoro={pomodoro}
      />

      <section className="panel checkin-panel">
        <div>
          <p className="eyebrow">上下班打卡</p>
          <h2>
            {checkinSummary.status === 'working'
              ? '今天正在工作中'
              : checkinSummary.status === 'finished'
                ? '今天已下班'
                : '今天还没有打卡'}
          </h2>
          <p className="muted">
            {checkinSummary.status === 'working'
              ? `上班时间 ${formatTime(checkinSummary.firstClockInAt)}`
              : checkinSummary.status === 'finished'
                ? `${formatTime(checkinSummary.firstClockInAt)} - ${formatTime(checkinSummary.lastClockOutAt)} · 共 ${formatDuration(checkinSummary.workedSeconds)}`
                : '点击打卡后开始记录今天的工作时间。'}
          </p>
        </div>
        <div className="checkin-actions">
          <button type="button" className="button ghost" onClick={onNewCheckin}>
            补卡
          </button>
          {checkinSummary.status === 'working' ? (
            <button type="button" className="button primary" onClick={onClockOut}>
              下班打卡
            </button>
          ) : (
            <button type="button" className="button primary" onClick={onClockIn}>
              {checkinSummary.status === 'finished' ? '再次上班打卡' : '上班打卡'}
            </button>
          )}
        </div>
      </section>

      {activeTimer && (
        <section className="panel active-timer-panel">
          <div>
            <span className="pulse-dot" />
            <div>
              <p className="eyebrow">正在计时</p>
              <h2>{activeTask?.title ?? '未关联任务'}</h2>
              <p className="muted">开始于 {formatTime(activeTimer.startedAt)}</p>
            </div>
          </div>
          <div className="active-timer-right">
            <strong>{formatDuration(activeTimerSeconds)}</strong>
            <button type="button" className="button ghost" onClick={onStopTimer}>
              停止
            </button>
          </div>
        </section>
      )}

      <section className="panel">
        <div className="section-header compact">
          <div>
            <h2>时间明细</h2>
            <p>最近 30 条记录</p>
          </div>
          {timeEntries.length > 0 && (
            <button
              type="button"
              className="button ghost small danger-text"
              onClick={() => {
                if (window.confirm('确定清空所有时间记录吗？')) {
                  onClearTimeEntries()
                }
              }}
            >
              清空时间
            </button>
          )}
        </div>

        {sortedEntries.length > 0 ? (
          <div className="time-list">
            {sortedEntries.map((entry) => {
              const task = entry.taskId ? taskMap.get(entry.taskId) : null
              const seconds = durationSeconds(entry.startedAt, entry.endedAt)
              return (
                <article className="time-row" key={entry.id}>
                  <div className={`time-type ${entry.type}`}>
                    {entry.type === 'focus' ? '专注' : '打卡'}
                  </div>
                  <div className="time-row-main">
                    <strong>{task?.title ?? '未关联任务'}</strong>
                    <small>
                      {toDateKey(entry.startedAt)} {formatTime(entry.startedAt)} -{' '}
                      {entry.endedAt ? formatTime(entry.endedAt) : '进行中'}
                    </small>
                  </div>
                  <div className="time-duration">
                    <span>
                      {formatDuration(seconds)}
                      {!entry.endedAt && ' · 计时中'}
                    </span>
                    <button
                      type="button"
                      className="icon-button row-delete"
                      aria-label="删除时间记录"
                      onClick={() => {
                        if (window.confirm('确定删除这条时间记录吗？')) {
                          onDeleteTimeEntry(entry.id)
                        }
                      }}
                    >
                      ×
                    </button>
                  </div>
                </article>
              )
            })}
          </div>
        ) : (
          <p className="muted">还没有时间记录。</p>
        )}
      </section>

      <section className="panel">
        <div className="section-header compact">
          <div>
            <h2>打卡历史</h2>
            <p>
              {checkinPeriodLabel(period)} 共 {periodCheckins.length} 条
              {periodStats.days > 0 && ` · ${periodStats.days} 天 ${formatDuration(periodStats.totalSeconds)}`}
              {overlappingCheckins.size > 0 && ` · ${overlappingCheckins.size} 条时间重叠，请修改或删除其中一条`}
              {exportMessage && ` · ${exportMessage}`}
            </p>
          </div>
          <div className="section-actions">
            <select
              className="compact-select"
              aria-label="年份"
              value={historyYear}
              onChange={(event) => setHistoryYear(event.target.value)}
            >
              {years.map((year) => (
                <option key={year} value={year}>
                  {year} 年
                </option>
              ))}
              <option value="">全部年份</option>
            </select>
            <select
              className="compact-select"
              aria-label="月份"
              value={historyYear ? historyMonth : ''}
              disabled={!historyYear}
              onChange={(event) => setHistoryMonth(event.target.value)}
            >
              <option value="">全年</option>
              {Array.from({ length: 12 }, (_, index) => `${index + 1}`).map((month) => (
                <option key={month} value={month}>
                  {month} 月
                </option>
              ))}
            </select>
            <button type="button" className="button ghost small" onClick={() => void exportCheckins()}>
              导出 CSV
            </button>
          {checkins.length > 0 && (
            <button
              type="button"
              className="button ghost small danger-text"
              onClick={() => {
                if (window.confirm('确定清空所有打卡记录吗？')) {
                  onClearCheckins()
                }
              }}
            >
              清空打卡
            </button>
          )}
          </div>
        </div>

        {periodCheckins.length > 0 ? (
          <ul className="simple-list">
            {periodCheckins.map((checkin) => (
              <li key={checkin.id}>
                <span>
                  {checkin.date} · {formatTime(checkin.clockInAt)}
                  {checkin.note && <small className="checkin-tag">{checkin.note}</small>}
                  {overlappingCheckins.has(checkin.id) && (
                    <small
                      className="checkin-tag is-warning"
                      title="和另一条打卡的时间重叠，本月统计会把重叠部分算两次"
                    >
                      时间重叠
                    </small>
                  )}
                </span>
                <span className="simple-list-actions">
                  <small>{checkin.clockOutAt ? `下班 ${formatTime(checkin.clockOutAt)}` : '进行中'}</small>
                  <button
                    type="button"
                    className="button ghost small"
                    onClick={() => onEditCheckin(checkin)}
                  >
                    修改
                  </button>
                  <button
                    type="button"
                    className="icon-button row-delete"
                    aria-label="删除打卡记录"
                    onClick={() => {
                      if (window.confirm('确定删除这条打卡记录吗？')) {
                        onDeleteCheckin(checkin.id)
                      }
                    }}
                  >
                    ×
                  </button>
                </span>
              </li>
            ))}
          </ul>
        ) : (
          <p className="muted">
            {checkins.length > 0 ? `${checkinPeriodLabel(period)}没有打卡记录。` : '还没有打卡记录。'}
          </p>
        )}
      </section>
    </div>
  )
}
