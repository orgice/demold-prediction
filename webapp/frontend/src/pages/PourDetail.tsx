// [화면] 회차 상세 ( /pours/3 ) — 화면설계서 9~12쪽
// 위쪽: 회차 이름·타설 시작·센서. 아래: 탭 4개
//   강도 예측       PredictionTab  (예측 강도, 해체 가능 시각, 그래프)
//   타설 시점 확인  PourTimeTab    (타설일 측압 그래프, 실제 타설 시각 입력)
//   공시체 결과     TestsTab       (압축강도 시험 결과 입력)
//   설정            SettingsTab    (기본 정보, 연결 센서, CSV 데이터 추가·이름 변경·삭제, 제외 구간, 회차 삭제) → PourSettings.tsx
// 지금 탭은 주소 뒤 ?tab=... 에 기록돼 새로고침해도 유지된다.
// 보기 계정: 설정 탭과 입력·수정·삭제 버튼을 숨기고 조회만 보여 준다 (useCanEdit).
import { useMemo, useState } from "react";
import { Link, useParams, useSearchParams } from "react-router-dom";
import { api, MEMBER_LABEL, Pour, Prediction, StrengthTest, StrengthTestIn } from "../api/client";
import { useAuth, useCanEdit } from "../auth/AuthContext";
import { Chart, sensorColor, useChartTheme } from "../components/Chart";
import { ErrorBox, Info, Loading, memberMilestones, MilestoneRow, NO_START_VIEWER_MSG, targetState, useAsync } from "../components/common";
import { StrengthChart, TempChart, testPoints } from "../components/StrengthChart";
import { fmtAge, fmtDateTime, fmtFull, fromInput, toInput } from "../format";
import SettingsTab from "./PourSettings";

type Tab = "predict" | "pourtime" | "tests" | "settings";
// [탭 이름(주소용), 화면에 보이는 글자]
const TABS: [Tab, string][] = [
  ["predict", "강도 예측"], ["pourtime", "타설 시점 확인"], ["tests", "공시체 결과"], ["settings", "설정"],
];

export default function PourDetail() {
  const id = Number(useParams().id);
  const pour = useAsync(() => api.pour(id), [id]);
  const [params, setParams] = useSearchParams();
  const canEdit = useCanEdit();
  const tabs = canEdit ? TABS : TABS.filter(([k]) => k !== "settings");   // 설정 탭은 전부 편집이라 보기 계정에게 숨김
  const tab = (tabs.find(([k]) => k === params.get("tab"))?.[0] ?? "predict") as Tab;
  const setTab = (t: Tab) => setParams(t === "predict" ? {} : { tab: t }, { replace: true });
  const aiOn = useAuth().user?.ai_enabled !== false;   // AI 상담을 쓰지 않는 서버면 질문 버튼을 숨긴다
  const [version, setVersion] = useState(0); // 저장 후 예측 다시 계산
  // 다른 탭에서 저장하면: 회차 정보를 다시 불러오고, 강도 예측도 새로 계산하게 한다
  const changed = () => { pour.reload(); setVersion((v) => v + 1); };

  if (pour.error) return (
    <main className="page">
      <ErrorBox error={pour.error} onRetry={pour.reload} />
      <div className="actions start mt-2"><Link to="/pours" className="btn">타설 이력</Link></div>
    </main>
  );
  if (!pour.data) return <main className="page"><Loading /></main>;
  const p = pour.data;
  return (
    <main className="page">
      <div className="page-head">
        <div>
          <h1>{p.name}{p.member && <span className="badge neutral badge-gap">{MEMBER_LABEL[p.member]}</span>}</h1>
          <div className="muted small">
            {p.site ? `${p.site} · ` : ""}타설 시작 {fmtFull(p.pour_start ?? p.detected_start)}{" "}
            {p.pour_start ? <span className="badge neutral">확정</span>
              : p.detected_start ? <span className="badge warn">자동 추정 — 확인 필요</span>
              : <span className="badge warn">타설 시각 미입력</span>}
            {" "}· 센서 {p.sensors.join(", ")}
          </div>
        </div>
        {/* 선택 회차를 AI 상담으로 넘긴다 (DESIGN.md 12.5) */}
        {aiOn && <Link to={`/assistant?pour=${p.id}`} className="btn">이 타설에 질문하기</Link>}
      </div>
      <div className="tabs">
        {tabs.map(([k, label]) => (
          <button key={k} className={tab === k ? "active" : ""} onClick={() => setTab(k)}>{label}</button>
        ))}
      </div>
      {tab === "predict" && <PredictionTab pour={p} version={version} onTab={setTab} />}
      {tab === "pourtime" && <PourTimeTab pour={p} onSaved={changed} />}
      {tab === "tests" && <TestsTab pour={p} onSaved={changed} />}
      {tab === "settings" && <SettingsTab pour={p} onSaved={changed} />}
    </main>
  );
}

// ---------------- 강도 예측 ----------------
/** 강도 예측 탭: 목표 도달 요약 → KPI(현재·28일) → 예측 곡선과 해체 시각 → 내부온도 → 모델 정보 (DESIGN.md 12.2) */
function PredictionTab({ pour, version, onTab }: { pour: Pour; version: number; onTab: (t: Tab) => void }) {
  const latest = useAsync(() => api.prediction(pour.id), [pour.id, version]);
  const canEdit = useCanEdit();
  // 타설 시각이 없으면 서버 안내('설정에서 입력…')는 편집 계정용이라, 보기 계정에는 담당자 요청 안내로
  if (latest.error && !canEdit && !pour.pour_start && !pour.detected_start)
    return <div className="alert warn">{NO_START_VIEWER_MSG}</div>;
  if (latest.error) return <ErrorBox error={latest.error} onRetry={latest.reload} />;
  const pred = latest.data;
  if (!pred) return <Loading text="예측 계산 중…" />;

  return (
    <>
      <TargetSummary pour={pour} pred={pred} onTab={onTab} />
      <div className="grid kpis">
        <div className="kpi">
          <div className="label">현재 예측 강도</div>
          <div className="value">{pred.current_strength.toFixed(1)}<span className="unit">MPa</span></div>
          <div className="sub">90% 범위 {pred.current_range[0].toFixed(1)}–{pred.current_range[1].toFixed(1)}</div>
        </div>
        <div className="kpi">
          <div className="label">28일 예측 강도</div>
          <div className="value">{pred.strength_28d.toFixed(1)}<span className="unit">MPa</span></div>
          <div className="sub">
            {pred.design_ratio_28d != null
              ? <>설계강도 대비 {(pred.design_ratio_28d * 100).toFixed(0)}%{pred.design_ratio_28d < 1 && <span className="text-warn"> · 양생 관리 필요</span>}</>
              : "설계강도 미입력 (설정 탭)"}
          </div>
        </div>
      </div>

      <div className="grid split">
        <div className="card">
          <div className="card-head">
            <h3>최초 예측과 실측 기반 추정
              <Info align="right">회색 점선은 최초 예측(타설 후 24시간 시점), 파랑 실선은 실측 온도로 계산한 값, 주황 점선은 현재 시점에서 이어지는 수정 예측입니다. 옅은 파랑 음영은 90% 범위입니다. 범례에 마우스를 올려도 설명이 나옵니다.</Info>
            </h3>
          </div>
          <StrengthChart pred={pred} />
        </div>
        <div className="card stack">
          <h3>해체 가능 예상 시각
            <Info align="left">벽·기둥 측면 5 MPa, 슬래브 밑면 14 MPa (KCS 14 20 12). 보수적 시각은 90% 하한이 기준에 닿는 시각이며, 현장 판단은 이 시각 기준을 권장합니다.</Info>
          </h3>
          <div className="milestones">{pred.milestones.map((m) => (
            <MilestoneRow key={m.label} m={m}
              baseAgeH={pred.baseline?.milestones.find((b) => b.label === m.label)?.expected_age_h} />
          ))}</div>
        </div>
      </div>

      <div className="card">
        <div className="card-head"><h3>콘크리트 내부온도<Info align="right">점선은 최근 24시간 온도 패턴이 반복된다고 가정한 예측입니다.</Info></h3></div>
        <TempChart pred={pred} />
      </div>

      <details className="card small">
        <summary>모델 정보</summary>
        <div className="muted mt-2">
          {pred.model.method} ·{" "}
          {pred.model.fixed_curve
            ? "고정 곡선 (학습할 공시체 회차가 2개 미만)"
            : `학습 회차 ${pred.model.train_pours.join(", ")}번 (이 회차 제외), 공시체 ${pred.model.train_specimens}개`} ·
          곡선 Su={pred.model.params.Su} MPa, k={pred.model.params.k}, M0={pred.model.params.M0} ℃·일 ·
          σ={pred.model.sigma} · {pred.model.forecast}
        </div>
        <div className="muted" style={{ marginTop: 4 }}>
          보정 배율 {pred.model.calibrated ? `×${pred.model.calibration_scale.toFixed(2)} (현장양생 시험 ${testPoints(pred, true).length}회)` : "없음"}
        </div>
      </details>
    </>
  );
}

/** 상단 요약: 현재 상태 · 해당 부재 목표 시각(예상·보수적) · 보정 · 데이터 기준 시각. 입력이 필요하면 해당 탭으로 */
function TargetSummary({ pour, pred, onTab }: { pour: Pour; pred: Prediction; onTab: (t: Tab) => void }) {
  const canEdit = useCanEdit();
  const targets = memberMilestones(pour.member, pred.milestones);
  const calibTests = testPoints(pred, true).length;
  return (
    <section className="card target-summary" aria-label="목표 도달 요약">
      <div className="ts-main">
        {targets.length === 0 ? (
          <>
            <div className="ts-label">현재 상태</div>
            <div className="ts-title">부재 미설정</div>
            <div className="small muted">부재(벽·기둥 / 슬래브)를 정하면 해당 해체 기준의 도달 예상 시각을 여기에 보여 줍니다.</div>
            {canEdit && <div><button className="btn sm" onClick={() => onTab("settings")}>부재 설정하기</button></div>}
          </>
        ) : targets.map((m) => {
          const st = targetState(m);
          return (
            <div key={m.label} className="ts-target">
              <div className="ts-label">{m.label}</div>
              <div className="ts-title">
                <span className={`badge ${st.cls}`}>{st.text}</span>
              </div>
              {m.expected && !m.reached_at_as_of && (
                <div className="ts-times">
                  <div><span className="tiny">예상</span><b>{fmtDateTime(m.expected)}</b><span className="tiny">타설 후 {fmtAge(m.expected_age_h)}</span></div>
                  <div><span className="tiny">보수적 (90% 하한)</span><b>{fmtDateTime(m.conservative)}</b><span className="tiny">타설 후 {fmtAge(m.conservative_age_h)}</span></div>
                </div>
              )}
            </div>
          );
        })}
      </div>
      <div className="ts-side">
        <div className="ts-row">
          <span className="tiny">보정</span>
          {pred.model.calibrated
            ? <span><span className="badge good">공시체 결과 반영됨</span> <span className="tiny">{calibTests}회</span></span>
            : <span><span className="badge neutral">공시체 미입력</span>{canEdit && <> <button className="btn sm" onClick={() => onTab("tests")}>입력</button></>}</span>}
        </div>
        <div className="ts-row">
          <span className="tiny">타설 시각</span>
          {pour.pour_start
            ? <span className="badge good">확정</span>
            : <span><span className="badge warn">미확정</span>{canEdit && <> <button className="btn sm" onClick={() => onTab("pourtime")}>확인</button></>}</span>}
        </div>
        <div className="ts-row"><span className="tiny">예측 계산 기준</span><span className="small">{fmtDateTime(pred.as_of)}</span></div>
        <div className="ts-row"><span className="tiny">마지막 센서 데이터</span><span className="small">{fmtDateTime(pred.data_end)}</span></div>
      </div>
      <div className="tiny ts-note">예측 기준 도달은 현장 해체 승인이 아닙니다. 해체 승인은 현장 시공 측이 합니다.</div>
    </section>
  );
}

// ---------------- 타설 시점 확인 ----------------
/** 타설 시점 확인 탭: 타설일 1분 측압 그래프(추정·확정 시각 표시) + 실제 타설 시각 입력 */
function PourTimeTab({ pour, onSaved }: { pour: Pour; onSaved: () => void }) {
  const th = useChartTheme();
  const canEdit = useCanEdit();
  const day = useAsync(() => api.pourDay(pour.id), [pour.id, pour.detected_start, pour.pour_start]);
  const [start, setStart] = useState(toInput(pour.pour_start));
  const [end, setEnd] = useState(toInput(pour.pour_end));
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  /** 확정 시각 저장 (null을 보내면 확정 해제 → 자동 추정값으로 돌아감) */
  const save = async (s: string | null, e: string | null) => {
    setErr(null);
    try {
      await api.updatePour(pour.id, { pour_start: s, pour_end: e });
      setMsg("저장했습니다. 강도 예측이 새 타설 시각으로 다시 계산됩니다.");
      onSaved();
    } catch (x) { setErr((x as Error).message); }
  };
  /** 저장된 타설일로 자동 추정을 다시 돌린다 */
  const redetect = async () => {
    setErr(null);
    try { await api.detect(pour.id); setMsg("자동 추정을 다시 했습니다."); onSaved(); }
    catch (x) { setErr((x as Error).message); }
  };

  const option = useMemo(() => {
    if (!day.data) return null;
    const marks = [
      // 시작 라벨은 아래, 종료 라벨은 위 (두 시각이 가까워도 겹치지 않게)
      pour.detected_start && { xAxis: pour.detected_start, name: "추정 시작", lineStyle: { type: "dashed" }, label: { position: "start" } },
      pour.detected_end && { xAxis: pour.detected_end, name: "추정 종료", lineStyle: { type: "dashed" }, label: { position: "end" } },
      pour.pour_start && { xAxis: pour.pour_start, name: "확정 시작", lineStyle: { type: "solid", width: 2 }, label: { position: "start" } },
      pour.pour_end && { xAxis: pour.pour_end, name: "확정 종료", lineStyle: { type: "solid", width: 2 }, label: { position: "end" } },
    ].filter(Boolean);
    return {
      tooltip: { trigger: "axis", valueFormatter: (v: number) => (v == null ? "—" : `${Number(v).toFixed(1)} kg`) },
      xAxis: { type: "time" },
      yAxis: { type: "value", name: "측압 (kg)" },
      dataZoom: [{ type: "inside" }, { type: "slider", height: 18, bottom: 4 }],
      series: Object.entries(day.data.series).map(([mac, pts], i) => ({
        name: mac, type: "line", symbol: "none", data: pts.map(([t, v]) => [t.replace("T", " "), v]),
        lineStyle: { width: 1.5, color: sensorColor(mac, i) }, itemStyle: { color: sensorColor(mac, i) },
        ...(i === 0 ? { markLine: { symbol: "none", label: { formatter: "{b}", color: th.text },
          lineStyle: { color: th.strong }, data: marks.map((m) => ({ ...(m as object), xAxis: String((m as { xAxis: string }).xAxis).replace("T", " ") })) } } : {}),
      })),
    };
  }, [day.data, pour, th]);

  return (
    <>
      <div className="card">
        <div className="card-head">
          <h3>타설일 측압
            <Info align="right">1분 중앙값, 60 kg 초과값은 제거했습니다. 타설 중에는 측압이 층마다 계단식으로 오르고, 끝나면 최고점 이후 서서히 내려갑니다. 짧게 튀는 값은 거푸집 설치 중 망치질일 수 있습니다.</Info>
          </h3>
          {canEdit && <button className="btn sm" onClick={redetect}>자동 추정 다시 하기</button>}
        </div>
        <div className="tiny mb-2">드래그·휠로 확대해 시작과 종료를 확인하세요.</div>
        {day.loading && <Loading />}
        <ErrorBox error={day.error} onRetry={day.reload} />
        {option && Object.keys(day.data!.series).length > 0 ? <Chart option={option} height={400} />
          : !day.loading && <div className="alert info">이 날짜의 측압 데이터가 없습니다.</div>}
      </div>
      {canEdit && <div className="card stack">
        <h3>타설 시각 확정
          <Info align="right">실제 시각(작업일지·레미콘 송장)을 알면 입력하세요. 적산온도는 타설 시작부터 계산합니다.</Info>
        </h3>
        <div className="small muted">자동 추정 {fmtFull(pour.detected_start)} ~ {fmtFull(pour.detected_end)}</div>
        <div className="form-row">
          <label className="field">타설 시작<input type="datetime-local" value={start} onChange={(e) => setStart(e.target.value)} /></label>
          <label className="field">타설 종료<input type="datetime-local" value={end} onChange={(e) => setEnd(e.target.value)} /></label>
          <div className="actions start">
            <button className="btn primary" onClick={() => save(fromInput(start), fromInput(end))}>저장</button>
            <button className="btn" onClick={() => { setStart(toInput(pour.detected_start)); setEnd(toInput(pour.detected_end)); }}>
              추정값 넣기
            </button>
            {pour.pour_start && <button className="btn" onClick={() => { setStart(""); setEnd(""); save(null, null); }}>확정 해제</button>}
          </div>
        </div>
        {msg && <div className="alert info">{msg}</div>}
        <ErrorBox error={err} />
      </div>}
    </>
  );
}

// ---------------- 공시체 결과 ----------------
/** 빈 입력칸 (현장양생 기본) */
const emptyTest = (): StrengthTestIn => ({
  test_datetime: "", nominal_age_day: null, curing: "field", s1: null, s2: null, s3: null, note: null,
});

/** 공시체 결과 탭: 평균 압축강도 하나를 입력. 현장양생 결과는 이 회차 예측 보정에 쓰인다 */
function TestsTab({ pour, onSaved }: { pour: Pour; onSaved: () => void }) {
  const canEdit = useCanEdit();   // 보기 계정은 결과 목록만
  const tests = useAsync(() => api.tests(pour.id), [pour.id]);
  const [form, setForm] = useState<StrengthTestIn>(emptyTest());
  const [editing, setEditing] = useState<number | null>(null);
  const [err, setErr] = useState<string | null>(null);

  const num = (v: string) => (v === "" ? null : Number(v));
  const submit = async () => {
    setErr(null);
    if (!form.test_datetime) return setErr("시험 일시를 입력하세요.");
    if (form.s1 == null) return setErr("평균 압축강도를 입력하세요.");
    try {
      if (editing) await api.updateTest(pour.id, editing, form);
      else await api.addTest(pour.id, form);
      setForm(emptyTest()); setEditing(null); tests.reload(); onSaved();
    } catch (e) { setErr((e as Error).message); }
  };
  const edit = (t: StrengthTest) => {
    setEditing(t.id);
    // 평균 하나만 다룬다: 예전에 3개로 넣은 결과는 평균값으로 바꿔 저장된다
    setForm({ ...t, test_datetime: t.test_datetime.slice(0, 19), s1: t.average, s2: null, s3: null });
  };
  const remove = async (t: StrengthTest) => {
    if (!confirm(`${fmtFull(t.test_datetime)} 시험 결과를 삭제할까요?`)) return;
    await api.deleteTest(pour.id, t.id); tests.reload(); onSaved();
  };

  return (
    <>
      {canEdit && <div className="card stack">
        <h3>{editing ? "공시체 결과 수정" : "공시체 결과 입력"}
          <Info align="right">재령 1.6일 이하 현장양생 결과는 이 회차 예측 보정에 쓰입니다 (1일 공시체 하나로도 14 MPa 도달 시각 오차가 크게 줄어듭니다). 수중양생 결과는 기록만 하고 보정에는 쓰지 않습니다.</Info>
        </h3>
        <div className="small muted">시험기관 보고서의 평균 압축강도(MPa)를 입력합니다.</div>
        <div className="form-row">
          <label className="field">시험 일시<input type="datetime-local" value={toInput(form.test_datetime)}
            onChange={(e) => setForm({ ...form, test_datetime: fromInput(e.target.value) ?? "" })} /></label>
          <label className="field">재령 (일)<input type="number" value={form.nominal_age_day ?? ""}
            onChange={(e) => setForm({ ...form, nominal_age_day: num(e.target.value) })} /></label>
          <label className="field">양생<select value={form.curing} onChange={(e) => setForm({ ...form, curing: e.target.value as "field" | "water" })}>
            <option value="field">현장양생</option><option value="water">수중양생</option></select></label>
          <label className="field">평균 압축강도 (MPa)<input type="number" step="0.1" value={form.s1 ?? ""}
            onChange={(e) => setForm({ ...form, s1: num(e.target.value), s2: null, s3: null })} /></label>
        </div>
        <div className="actions">
          {editing && <button className="btn" onClick={() => { setEditing(null); setForm(emptyTest()); }}>취소</button>}
          <button className="btn primary" onClick={submit}>{editing ? "수정 저장" : "추가"}</button>
        </div>
        <ErrorBox error={err} />
      </div>}
      <div className="card table-wrap">
        <table>
          <thead><tr><th>시험 일시</th><th>재령</th><th>양생</th><th>평균 압축강도 (MPa)</th><th>비고</th>{canEdit && <th />}</tr></thead>
          <tbody>
            {tests.data?.map((t) => (
              <tr key={t.id}>
                <td>{fmtFull(t.test_datetime)}</td>
                <td>{t.nominal_age_day ?? "—"}일</td>
                <td>{t.curing === "field" ? "현장" : "수중"}</td>
                <td><b>{t.average?.toFixed(1) ?? "—"}</b></td>
                <td className="tiny">{t.note}</td>
                {canEdit && <td className="nowrap">
                  <button className="btn sm" onClick={() => edit(t)}>수정</button>{" "}
                  <button className="btn sm danger" onClick={() => remove(t)}>삭제</button>
                </td>}
              </tr>
            ))}
          </tbody>
        </table>
        {tests.data?.length === 0 && <div className="muted small table-empty">아직 입력된 결과가 없습니다.</div>}
      </div>
    </>
  );
}

