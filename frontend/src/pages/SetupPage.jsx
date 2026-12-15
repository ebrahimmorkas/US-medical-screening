import { useCallback, useEffect, useState } from 'react';
import DatePicker from '../components/DatePicker.jsx';
import ModeSetup from '../components/ModeSetup.jsx';
import TablesSetup from '../components/TablesSetup.jsx';
import TestsSetup from '../components/TestsSetup.jsx';
import FamilyUpload from '../components/FamilyUpload.jsx';
import WifiMachines from '../components/WifiMachines.jsx';
import { api } from '../api/client.js';
import { formatDate, todayString } from '../utils/date.js';

/** Admin only: set up a screening date (mode, tables, tests, people). */
export default function SetupPage() {
  const [date, setDate] = useState(todayString);
  const [dates, setDates] = useState([]);
  // Mode + tests, remembered with the date they belong to
  const [loaded, setLoaded] = useState({ date: null, settings: null, error: '' });
  const settings = loaded.date === date ? loaded.settings : null;
  const error = loaded.date === date ? loaded.error : '';

  const loadDates = useCallback(() => {
    api.getDates().then((data) => setDates(data.dates)).catch(() => {});
  }, []);
  useEffect(loadDates, [loadDates]);

  useEffect(() => {
    let current = true; // ignore late answers after switching to another date
    api
      .getScreening(date)
      .then((data) => current && setLoaded({ date, settings: data, error: '' }))
      .catch((err) => current && setLoaded({ date, settings: null, error: err.message }));
    return () => {
      current = false;
    };
  }, [date]);

  const onSettingsChange = (data) => {
    setLoaded({ date: data.screeningDate, settings: data, error: '' });
    loadDates();
  };

  const tableCount = dates.find((d) => d.date === date)?.tables ?? 0;
  const showTables = settings?.tableMode === 'assigned';
  let step = 0;

  return (
    <>
      <p className="muted page-subtitle">Setup for {formatDate(date)}</p>

      <DatePicker date={date} onChange={setDate} dates={dates} />

      {error && <p className="error">{error}</p>}
      {!settings && !error && <p className="muted">Loading…</p>}

      {/* key={date} gives each date a fresh screen with its own data */}
      {settings && (
        <>
          <ModeSetup
            key={`mode-${date}`}
            step={++step}
            date={date}
            mode={settings.tableMode}
            tableCount={tableCount}
            onChange={onSettingsChange}
          />
          {showTables && <TablesSetup key={`tables-${date}`} step={++step} date={date} onSaved={loadDates} />}
          <TestsSetup key={`tests-${date}`} step={++step} date={date} tests={settings.tests} onChange={onSettingsChange} />
          <FamilyUpload key={`people-${date}`} step={++step} date={date} onUploaded={loadDates} />
          <WifiMachines key={`wifi-${date}`} step={++step} date={date} tests={settings.tests} />
        </>
      )}
    </>
  );
}
