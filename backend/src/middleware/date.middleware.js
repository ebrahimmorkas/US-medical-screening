// Every screening has its own data, identified by its date (YYYY-MM-DD).
// Requires ?date=YYYY-MM-DD and puts it on req.screeningDate.
export const isValidDate = (value) => {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const d = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(d.getTime()) && d.toISOString().startsWith(value);
};

export const requireDate = (req, res, next) => {
  const date = String(req.query.date ?? '');
  if (!isValidDate(date)) {
    return res.status(400).json({ error: 'A valid screening date is required (?date=YYYY-MM-DD)' });
  }
  req.screeningDate = date;
  next();
};
