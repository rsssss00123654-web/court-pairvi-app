/// Read-only visible DOM extraction. No network requests, CAPTCHA access,
/// form submission, hidden data or writes. Validate identity in Dart.
const cnrDomScript = r'''
(headings) => {
  const origin = location.origin;
  if (origin !== 'https://services.ecourts.gov.in') {
    return JSON.stringify({origin, text: '', blocks: []});
  }
  const text = document.body ? document.body.innerText : '';
  if (text.length > 250000) return JSON.stringify({origin, tooLarge: true});
  const known = new Set(headings);
  const blocks = [];
  let active = null;
  let size = 0;
  const clean = s => String(s || '').replace(/\s+/g, ' ').trim();
  const key = s => clean(s).toLowerCase().replace(/\s*:$/, '').trim();
  const visible = e => {
    const style = getComputedStyle(e);
    return !e.hidden && style.display !== 'none' &&
      style.visibility !== 'hidden' && style.visibility !== 'collapse' &&
      style.opacity !== '0';
  };
  const boundary = h => {
    active = null;
    if (!known.has(h)) return;
    active = {heading: h, rows: []};
    blocks.push(active);
    if (blocks.length > 300) throw new Error('too-large');
  };
  const add = cells => {
    if (!active) return;
    const values = cells.map(clean);
    size += values.reduce((sum, value) => sum + value.length, 0);
    if (size > 250000) throw new Error('too-large');
    if (values.some(Boolean)) active.rows.push(values);
  };
  const headingTags = /^(H[1-6]|CAPTION|LEGEND)$/;
  const labelTags = /^(DIV|SPAN|P|B|STRONG|CENTER|LABEL|FONT|TD|TH)$/;
  const party = () => active && /^(petitioner and advocate|respondent and advocate)$/.test(active.heading);
  const numberPrefix = /^[0-9०-९٠-٩۰-۹０-９]+\s*[.)]\s*.+/;
  const counselLabel = /^(?:advocates?|counsel|lawyers?)(?:$|[ :–—-])/i;
  const partyLines = text => {
    const names = [];
    for (const line of text.split(/\n+/).map(clean)) {
      if (counselLabel.test(line)) break;
      if (numberPrefix.test(line)) names.push(line);
    }
    return names;
  };
  const digits = s => s.replace(/[०-९٠-٩۰-۹０-９]/g, c => {
    const code = c.charCodeAt(0);
    const zero = code >= 0xFF10 ? 0xFF10 : code >= 0x0966 ? 0x0966 :
      code >= 0x06F0 ? 0x06F0 : 0x0660;
    return String(code - zero);
  });
  const valueLabel = s => /^(first hearing date|next hearing date|case stage|court number and judge|decision date|disposal date|nature of disposal|case status)$/.test(key(s));
  const dateValue = s => /^(?:\d{1,2}[-/.]\d{1,2}[-/.]\d{4}|\d{4}-\d{2}-\d{2}|\d{1,2}(?:st|nd|rd|th)? [A-Za-z\u0900-\u097f]+ \d{4})$/i.test(digits(s));
  const courtValue = s => /^\d+\s*-\s*\S/.test(digits(s));
  const readTable = table => {
    if (table.querySelector('table')) {
      for (const child of table.children) walk(child);
      return;
    }
    if (table.caption && visible(table.caption)) walk(table.caption);
    const shownInTable = row => {
      for (let element = row; element && element !== table; element = element.parentElement) {
        if (!visible(element)) return false;
      }
      return true;
    };
    const rows = [...table.rows].filter(row => shownInTable(row) &&
      row.closest('table') === table).map(row =>
      [...row.cells].map(cell => ({
        text: visible(cell) ? cell.innerText || '' : '', span: cell.rowSpan
      })));
    let partyColumn = null;
    let counselOnly = false;
    for (let i = 0; i < rows.length; i++) {
      const cells = rows[i];
      if (!cells.length) continue;
      const values = cells.map(cell => clean(cell.text));
      const nonempty = values.filter(Boolean);
      if (nonempty.length === 1 && known.has(key(nonempty[0]))) {
        const h = key(nonempty[0]);
        const next = rows[i + 1] || [];
        if (h === 'case status' && active && next.length === 1 &&
            /^(pending|disposed|decided|closed|active|not disposed)$/i.test(clean(next[0].text))) {
          add([nonempty[0], next[0].text]);
          i++;
        } else if (h === 'case status' && active && cells.length > 1) {
          add(values);
        } else {
          boundary(h);
          partyColumn = null;
          counselOnly = false;
        }
        continue;
      }
      if (party()) {
        const role = active.heading.startsWith('petitioner') ? 'petitioner' : 'respondent';
        const label = new RegExp('^(?:name of (?:the )?)?' + role + 's?(?: name)?$');
        const partyCols = values.flatMap((text, index) => label.test(key(text)) ? [index] : []);
        if (partyCols.length === 1) {
          partyColumn = partyCols[0];
          counselOnly = false;
          continue;
        }
        if (cells.length === 1 && counselLabel.test(key(values[0]))) {
          counselOnly = true;
          continue;
        }
        if (counselOnly) continue;
        if (partyColumn !== null) {
          if (cells[partyColumn]) {
            for (const line of partyLines(cells[partyColumn].text)) add([line]);
          }
        } else {
          // Without role headings, independently numbered cells are ambiguous.
          const options = cells.map(cell => partyLines(cell.text)).filter(list => list.length);
          if (options.length === 1) for (const line of options[0]) add([line]);
        }
        continue;
      }
      // Some responsive tables combine multiple values in a spanning
      // cell. Only map provable line/label pairs or a uniquely typed value.
      if (cells.length === 2 && cells[1].span > 1 && cells[1].span <= 8) {
        const count = cells[1].span;
        const parts = cells[1].text.split(/\n+/).map(clean).filter(Boolean);
        const following = rows.slice(i + 1, i + count);
        if (following.length === count - 1 && valueLabel(cells[0].text) &&
            following.every(r => r.length === 1 && valueLabel(r[0].text))) {
          const labels = [cells[0].text, ...following.map(r => r[0].text)];
          const matchesType = (label, value) => {
            const k = key(label);
            return k.endsWith('date') ? dateValue(value) :
              k === 'court number and judge' ? courtValue(value) :
              k === 'case stage' ? !dateValue(value) && !courtValue(value) : true;
          };
          if (parts.length === labels.length &&
              labels.every((label, j) => matchesType(label, parts[j]))) {
            labels.forEach((label, j) => add([label, parts[j]]));
          } else {
            // Do not guess which of two possible date fields a value belongs to.
            const dates = parts.filter(dateValue), courts = parts.filter(courtValue);
            const dateCount = labels.filter(label => key(label).endsWith('date')).length;
            for (const label of labels) {
              const k = key(label);
              const value = k.endsWith('date') && dateCount === 1 && dates.length === 1 ? dates[0] :
                k === 'court number and judge' && courts.length === 1 ? courts[0] : '';
              add([label, value]);
            }
          }
          i += count - 1;
          continue;
        }
        if (following.some(r => r.length === 1 && valueLabel(r[0].text))) {
          add([cells[0].text, '']);
          continue;
        }
      }
      add(values);
    }
  };
  function walk(e) {
    if (!visible(e) || /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|INPUT|SELECT|TEXTAREA|BUTTON|IFRAME)$/.test(e.tagName)) return;
    if (e.tagName === 'TABLE') {
      readTable(e);
      return;
    }
    if ((headingTags.test(e.tagName) || labelTags.test(e.tagName)) &&
        !e.querySelector('table')) {
      const h = key(e.innerText);
      if (known.has(h)) {
        boundary(h);
        return;
      }
      if (headingTags.test(e.tagName)) {
        boundary('');
        return;
      }
    }
    if (!e.children.length) {
      if (party()) {
        // Keep explicit role boundaries for the Dart reader rather than
        // flattening a numbered counsel list into a respondent list.
        for (const line of (e.innerText || '').split(/\n+/).map(clean)) {
          if (numberPrefix.test(line) || counselLabel.test(line)) add([line]);
        }
      }
      return;
    }
    for (const child of e.children) walk(child);
  }
  try {
    if (document.body) walk(document.body);
    return JSON.stringify({origin, text, blocks});
  } catch (error) {
    if (error && error.message === 'too-large') return JSON.stringify({origin, tooLarge: true});
    return JSON.stringify({origin, text, blocks: []});
  }
}
''';
