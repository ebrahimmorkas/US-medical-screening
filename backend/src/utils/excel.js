import ExcelJS from 'exceljs';

export const ITS_REGEX = /^\d{8}$/;

export const SHEETS = { hof: 'HOF', family: 'Family Members' };
const COLUMNS = ['Sr No.', 'Name', 'ITS Number', 'HOF ID', 'Photo'];

const badRequest = (message) => Object.assign(new Error(message), { status: 400 });

const cellToString = (value) => {
  if (value === null || value === undefined) return '';
  if (typeof value === 'object') {
    if ('result' in value) return cellToString(value.result); // formula
    if ('text' in value) return String(value.text).trim(); // hyperlink
    if (Array.isArray(value.richText)) return value.richText.map((r) => r.text).join('').trim();
  }
  return String(value).trim();
};

// Finds the header row (within the first 10 rows) and the Name / ITS / HOF ID columns.
const findColumns = (sheet) => {
  for (let r = 1; r <= Math.min(10, sheet.rowCount); r += 1) {
    const cols = {};
    sheet.getRow(r).eachCell((cell, c) => {
      const h = cellToString(cell.value).toLowerCase();
      if (/hof/.test(h)) cols.hof ??= c;
      else if (/its/.test(h)) cols.its ??= c;
      else if (/name/.test(h)) cols.name ??= c;
    });
    if (cols.its) return { headerRow: r, ...cols };
  }
  throw badRequest(`Sheet "${sheet.name}" has no "ITS Number" heading.`);
};

const readSheet = (sheet) => {
  const { headerRow, its, name, hof } = findColumns(sheet);
  const rows = [];
  for (let r = headerRow + 1; r <= sheet.rowCount; r += 1) {
    const row = sheet.getRow(r);
    const get = (c) => (c ? cellToString(row.getCell(c).value) : '');
    const record = { row: r, itsNumber: get(its), name: get(name), hofId: get(hof) };
    if (record.itsNumber || record.name || record.hofId) rows.push(record);
  }
  return rows;
};

/**
 * Reads the 2-sheet workbook: "HOF" and "Family Members".
 * Each sheet: Sr No. | Name | ITS Number | HOF ID | Photo (photo ignored for now).
 */
export const readFamilyWorkbook = async (buffer) => {
  const workbook = new ExcelJS.Workbook();
  try {
    await workbook.xlsx.load(buffer);
  } catch {
    throw badRequest('Could not read the file. Make sure it is a valid .xlsx file.');
  }

  const familySheet = workbook.worksheets.find((s) => /family|member/i.test(s.name));
  const hofSheet = workbook.worksheets.find((s) => s !== familySheet && /hof/i.test(s.name));

  const missing = [!hofSheet && `"${SHEETS.hof}"`, !familySheet && `"${SHEETS.family}"`].filter(Boolean);
  if (missing.length) {
    const found = workbook.worksheets.map((s) => `"${s.name}"`).join(', ') || 'none';
    throw badRequest(`Missing sheet ${missing.join(' and ')}. Sheets found: ${found}.`);
  }

  return {
    hofSheetName: hofSheet.name,
    familySheetName: familySheet.name,
    hofs: readSheet(hofSheet),
    members: readSheet(familySheet),
  };
};

export const buildTemplate = async () => {
  const workbook = new ExcelJS.Workbook();

  const addDataSheet = (title) => {
    const sheet = workbook.addWorksheet(title);
    sheet.columns = COLUMNS.map((header, i) => ({ header, width: [8, 32, 16, 16, 14][i] }));
    sheet.getColumn(3).numFmt = '@'; // ITS as text, keeps leading zeros
    sheet.getColumn(4).numFmt = '@';
    const header = sheet.getRow(1);
    header.font = { bold: true, color: { argb: 'FFFFFFFF' } };
    header.eachCell((cell) => {
      cell.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FF0F766E' } };
    });
    sheet.views = [{ state: 'frozen', ySplit: 1 }];
  };
  addDataSheet(SHEETS.hof);
  addDataSheet(SHEETS.family);

  const help = workbook.addWorksheet('Instructions');
  help.getColumn(1).width = 95;
  [
    'How to fill this file',
    '',
    `Sheet "${SHEETS.hof}": one row per Head of Family. HOF ID = the family's HOF ID.`,
    "   It is usually the same as the HOF's ITS Number; if left empty, the HOF's ITS Number is used.",
    `Sheet "${SHEETS.family}": one row per family member. HOF ID = the HOF ID of their family (same value as in "${SHEETS.hof}").`,
    '',
    'Example',
    `  ${SHEETS.hof}:            1 | Ahmed Ali   | 30123456 | 30123456   (or a different HOF ID, e.g. 50000001)`,
    `  ${SHEETS.family}: 1 | Fatema Ali  | 30123457 | 30123456   (must match the HOF's HOF ID)`,
    `  ${SHEETS.family}: 2 | Hussain Ali | 30123458 | 30123456`,
    '',
    'Rules',
    '- ITS Number and HOF ID must be exactly 8 digits.',
    '- Each HOF needs a different HOF ID.',
    `- Every HOF ID in "${SHEETS.family}" must be the HOF ID of a HOF in this file or one uploaded earlier.`,
    '- Do not rename the sheets or the headings. The Photo column is ignored for now.',
    '- Name is optional. If left empty on a re-upload, the name saved earlier is kept.',
    '- Uploading a person again updates their name / HOF; nothing is duplicated.',
    '- This Instructions sheet is ignored when uploading.',
  ].forEach((line) => help.addRow([line]));
  help.getRow(1).font = { bold: true, size: 14 };
  help.getRow(6).font = { bold: true };
  help.getRow(11).font = { bold: true };

  return workbook.xlsx.writeBuffer();
};
