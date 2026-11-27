--[[
den-format.lua — one source, two outputs (PDF and Word) for DEN papers.

PDF (LaTeX):
  * ::: {.figpair height="5.2cm"} with two images -> two panels side by side,
    each with its own "Gambar N." caption and a right-aligned source line.
  * ::: {.figsingle} -> one full-width figure.
  * The text "Catatan: ..." inside a figure div becomes a small note under the panels.
  * @fig-xxx / @tbl-xxx -> "Gambar~\ref{fig-xxx}" / "Tabel~\ref{tbl-xxx}".
  * ::: {.daftarreferensi} -> hanging-indent reference list.

Word (docx):
  * Figure divs -> Quarto two-column layout (Quarto numbers the figures),
    followed by the source and note in the "DEN Source" style.
  * Unnumbered headings -> "DEN Heading Unnumbered" style.
  * Title block rebuilt with the DEN styles of docx/reference-quarto.docx
    (masthead, title, authors, affiliation, corresponding author, abstract,
    keywords, JEL).

Image attributes used: source="..." (Sumber line).
]]

local is_latex = FORMAT:match('latex') ~= nil
local is_docx = FORMAT:match('docx') ~= nil

local function md_inlines(s)
  if not s or s == '' then return pandoc.Inlines({}) end
  local doc = pandoc.read(s, 'markdown')
  if #doc.blocks == 0 then return pandoc.Inlines({}) end
  return doc.blocks[1].content
end

local function latex(inlines)
  return (pandoc.write(pandoc.Pandoc({ pandoc.Plain(inlines) }), 'latex'):gsub('%s+$', ''))
end

-- cross-references ------------------------------------------------------
local function cite_to_ref(c)
  if #c.citations ~= 1 then return nil end
  local id = c.citations[1].id
  if id:match('^fig%-') then
    return pandoc.RawInline('latex', 'Gambar~\\ref{' .. id .. '}')
  elseif id:match('^tbl%-') then
    return pandoc.RawInline('latex', 'Tabel~\\ref{' .. id .. '}')
  end
  return nil
end

-- collect the figures inside a div ----------------------------------------
local function collect(div)
  local figs, notes = {}, {}
  for _, b in ipairs(div.content) do
    if b.t == 'Figure' then
      local img
      b:walk({ Image = function(i) img = img or i end })
      local cap = pandoc.utils.blocks_to_inlines(b.caption.long)
      local id = b.identifier ~= '' and b.identifier or (img and img.identifier) or ''
      table.insert(figs, { src = img.src, id = id, caption = cap, source = img.attributes['source'] or b.attributes['source'] })
    elseif (b.t == 'Para' or b.t == 'Plain') and #b.content == 1 and b.content[1].t == 'Image' then
      local img = b.content[1]
      table.insert(figs, { src = img.src, id = img.identifier, caption = img.caption, source = img.attributes['source'] })
    else
      table.insert(notes, b)
    end
  end
  return figs, notes
end

local function note_latex(notes)
  local parts = {}
  for _, b in ipairs(notes) do
    local inl = pandoc.utils.blocks_to_inlines({ b })
    inl = inl:walk({ Cite = cite_to_ref })
    table.insert(parts, latex(inl))
  end
  return table.concat(parts, ' ')
end

local function latex_pair(div)
  local figs, notes = collect(div)
  local h = div.attributes['height'] or '5.2cm'
  local L = { '\\begin{plainfigure}', '\\centering' }
  for k, f in ipairs(figs) do
    table.insert(L, '\\begin{minipage}[b]{0.485\\linewidth}\\centering')
    table.insert(L, '\\includegraphics[width=\\linewidth,height=' .. h .. ',keepaspectratio]{' .. f.src .. '}')
    table.insert(L, '\\end{minipage}' .. (k == 1 and '\\hfill' or '\\par'))
  end
  for k, f in ipairs(figs) do
    table.insert(L, '\\begin{minipage}[t]{0.485\\linewidth}')
    if f.source then table.insert(L, '\\figsource{' .. latex(md_inlines(f.source)) .. '}') end
    table.insert(L, '\\caption{' .. latex(f.caption) .. '}\\label{' .. f.id .. '}')
    table.insert(L, '\\end{minipage}' .. (k == 1 and '\\hfill' or ''))
  end
  if #notes > 0 then table.insert(L, '\\fignote{' .. note_latex(notes) .. '}') end
  table.insert(L, '\\end{plainfigure}')
  return pandoc.RawBlock('latex', table.concat(L, '\n'))
end

local function latex_single(div)
  local figs, notes = collect(div)
  local f = figs[1]
  local L = { '\\begin{plainfigure}', '\\centering', '\\includegraphics[width=\\linewidth]{' .. f.src .. '}' }
  if f.source then table.insert(L, '\\figsource{' .. latex(md_inlines(f.source)) .. '}') end
  table.insert(L, '\\caption{' .. latex(f.caption) .. '}\\label{' .. f.id .. '}')
  if #notes > 0 then table.insert(L, '\\fignote{' .. note_latex(notes) .. '}') end
  table.insert(L, '\\end{plainfigure}')
  return pandoc.RawBlock('latex', table.concat(L, '\n'))
end

local function source_para(figs, notes)
  -- one "Sumber" line (merged when both panels share a source) + notes, in DEN Source style
  local srcs, seen = {}, {}
  for _, f in ipairs(figs) do
    if f.source and not seen[f.source] then table.insert(srcs, f.source); seen[f.source] = true end
  end
  local inl = pandoc.Inlines({})
  if #srcs > 0 then
    inl:insert(pandoc.Str('Sumber:')); inl:insert(pandoc.Space())
    for k, s in ipairs(srcs) do
      if k > 1 then inl:insert(pandoc.Str(';')); inl:insert(pandoc.Space()) end
      inl:extend(md_inlines(s))
    end
    inl:insert(pandoc.Str('.'))
  end
  for _, b in ipairs(notes) do
    if #inl > 0 then inl:insert(pandoc.Space()) end
    inl:extend(pandoc.utils.blocks_to_inlines({ b }))
  end
  return pandoc.Div({ pandoc.Para(inl) }, pandoc.Attr('', {}, { ['custom-style'] = 'DEN Source' }))
end

local FIGNUM = {}   -- id -> number (Word only; LaTeX numbers its own floats)

local function seq_caption(num, caption)
  -- "Gambar N. Caption" with a Word SEQ field so Word can renumber it
  local inl = pandoc.Inlines({ pandoc.Str('Gambar'), pandoc.Space(),
    pandoc.RawInline('openxml', '<w:fldSimple w:instr=" SEQ Gambar \\* ARABIC "><w:r><w:t>' .. num .. '</w:t></w:r></w:fldSimple>'),
    pandoc.Str('.'), pandoc.Space() })
  inl:extend(caption)
  return pandoc.Div({ pandoc.Para(inl) }, pandoc.Attr('', {}, { ['custom-style'] = 'DEN Caption' }))
end

local function src_div(text)
  local inl = pandoc.Inlines({ pandoc.Str('Sumber:'), pandoc.Space() })
  inl:extend(md_inlines(text))
  return pandoc.Div({ pandoc.Para(inl) }, pandoc.Attr('', {}, { ['custom-style'] = 'DEN Source' }))
end

local function docx_figs(div, ncol)
  local figs, notes = collect(div)
  local w = (ncol > 1) and '7.9cm' or '17cm'   -- A4 text width is 17.6 cm
  local cells = {}
  for _, f in ipairs(figs) do
    local img = pandoc.Image({}, f.src, '', pandoc.Attr('', {}, { width = w }))
    local cell = { pandoc.Div({ pandoc.Para({ img }) }, pandoc.Attr('', {}, { ['custom-style'] = 'Figure' })) }
    if f.source then table.insert(cell, src_div(f.source)) end
    table.insert(cell, seq_caption(FIGNUM[f.id] or '?', f.caption))
    table.insert(cells, cell)
  end
  local out = {}
  if ncol > 1 then
    local tbl = pandoc.SimpleTable({}, { 'AlignLeft', 'AlignLeft' }, { 0.5, 0.5 }, {}, { cells })
    table.insert(out, pandoc.utils.from_simple_table(tbl))
  else
    for _, b in ipairs(cells[1]) do table.insert(out, b) end
  end
  if #notes > 0 then
    local inl = pandoc.Inlines({})
    for _, b in ipairs(notes) do
      if #inl > 0 then inl:insert(pandoc.Space()) end
      inl:extend(pandoc.utils.blocks_to_inlines({ b }))
    end
    table.insert(out, pandoc.Div({ pandoc.Para(inl) }, pandoc.Attr('', {}, { ['custom-style'] = 'DEN Source' })))
  end
  return out
end

local function docx_cite(c)
  if #c.citations ~= 1 then return nil end
  local id = c.citations[1].id
  if FIGNUM[id] then return pandoc.Str('Gambar\u{A0}' .. FIGNUM[id]) end
  if id:match('^tbl%-') then return pandoc.Str('Tabel\u{A0}1') end
  return nil
end

-- Word title block -------------------------------------------------------
local function styled(style, inlines)
  return pandoc.Div({ pandoc.Para(inlines) }, pandoc.Attr('', {}, { ['custom-style'] = style }))
end

local function meta_list(m)
  if m == nil then return {} end
  if m.t == 'MetaList' or (type(m) == 'table' and m[1] ~= nil) then return m end
  return { m }
end

local function docx_front(meta)
  local B = {}
  local s = pandoc.utils.stringify
  -- masthead: "Naskah Kebijakan No. N" and date, logo on the right
  local mast = pandoc.Inlines({ pandoc.Emph(pandoc.Inlines({ pandoc.Str('Naskah'), pandoc.Space(), pandoc.Str('Kebijakan'),
    pandoc.Space(), pandoc.Str('No.'), pandoc.Space(), pandoc.Str(meta.volume and s(meta.volume) or '') })) })
  mast:insert(pandoc.LineBreak())
  mast:insert(pandoc.Str(meta.published and s(meta.published) or ''))
  local logo = pandoc.Image({}, 'docx/den-logo.png', '', pandoc.Attr('', {}, { width = '2.2cm' }))
  local tbl = pandoc.SimpleTable({}, { 'AlignLeft', 'AlignRight' }, { 0.75, 0.25 }, {},
    { { { pandoc.Plain(mast) }, { pandoc.Plain({ logo }) } } })
  table.insert(B, pandoc.utils.from_simple_table(tbl))
  if meta.title then table.insert(B, styled('DEN Title', meta.title)) end
  -- authors: "A*, B, dan C"
  local authors = meta_list(meta.authors or meta.author)
  local ai = pandoc.Inlines({})
  local email
  for k, a in ipairs(authors) do
    if k > 1 then
      if k == #authors then ai:insert(pandoc.Space()); ai:insert(pandoc.Str('dan')); ai:insert(pandoc.Space())
      else ai:insert(pandoc.Str(',')); ai:insert(pandoc.Space()) end
    end
    ai:insert(pandoc.Str(s(a.name)))
    if a.corresponding == true or (a.corresponding and s(a.corresponding) == 'true') then
      ai:insert(pandoc.Superscript({ pandoc.Str('*') })); email = a.email and s(a.email)
    end
  end
  table.insert(B, styled('DEN Author', ai))
  local aff = meta_list(meta.affiliations)[1]
  if aff then
    local parts = { s(aff.name) }
    if aff.city then table.insert(parts, s(aff.city)) end
    if aff.country then table.insert(parts, s(aff.country)) end
    table.insert(B, styled('DEN Affiliation', { pandoc.Str(table.concat(parts, ', ')) }))
  end
  if email then
    table.insert(B, styled('DEN Corresponding', { pandoc.Str('*Penulis korespondensi:'), pandoc.Space(),
      pandoc.Link(email, 'mailto:' .. email) }))
  end
  if meta.abstract then
    table.insert(B, styled('DEN Abstract Title', { pandoc.Str('Abstrak') }))
    local abs = meta.abstract
    local ty = pandoc.utils.type(abs)
    local inl = (ty == 'Blocks' or abs.t == 'MetaBlocks') and pandoc.utils.blocks_to_inlines(abs) or abs
    table.insert(B, styled('DEN Abstract', inl))
  end
  local kw = meta_list(meta.keywords)
  if #kw > 0 then
    local t = {}
    for _, k in ipairs(kw) do table.insert(t, s(k)) end
    table.insert(B, styled('DEN Keywords', { pandoc.Strong({ pandoc.Str('Kata'), pandoc.Space(), pandoc.Str('kunci:') }), pandoc.Space(),
      pandoc.Str(table.concat(t, '; ')) }))
  end
  local jel = meta_list(meta.jel)
  if #jel > 0 then
    local t = {}
    for _, k in ipairs(jel) do table.insert(t, s(k)) end
    table.insert(B, styled('DEN Keywords', { pandoc.Strong({ pandoc.Str('Klasifikasi'), pandoc.Space(), pandoc.Str('JEL:') }),
      pandoc.Space(), pandoc.Str(table.concat(t, ', ')) }))
  end
  return B
end

-- filters ------------------------------------------------------------------
local blocks_filter = {
  Div = function(div)
    if div.classes:includes('figpair') then
      if is_latex then return latex_pair(div) end
    elseif div.classes:includes('figsingle') then
      if is_latex then return latex_single(div) end
    elseif div.classes:includes('daftarreferensi') and is_latex then
      local out = { pandoc.RawBlock('latex', '\\begin{daftarreferensi}') }
      for _, b in ipairs(div.content) do table.insert(out, b) end
      table.insert(out, pandoc.RawBlock('latex', '\\end{daftarreferensi}'))
      return out
    end
  end,
  Cite = function(c)
    if is_latex then return cite_to_ref(c) end
  end,
  Header = function(h)
    if is_docx and h.classes:includes('unnumbered') then
      return styled('DEN Heading Unnumbered', h.content)
    end
  end,
}

return {
  blocks_filter,
  {
    Pandoc = function(doc)
      if not is_docx then return nil end
      local n = 0
      doc:walk({ Div = function(d)
        if d.classes:includes('figpair') or d.classes:includes('figsingle') then
          local figs = collect(d)
          for _, f in ipairs(figs) do n = n + 1; FIGNUM[f.id] = n end
        end
      end })
      doc = doc:walk({ Div = function(d)
        if d.classes:includes('figpair') then return docx_figs(d, 2) end
        if d.classes:includes('figsingle') then return docx_figs(d, 1) end
      end })
      doc = doc:walk({ Cite = docx_cite })
      local front = docx_front(doc.meta)
      for i = #front, 1, -1 do table.insert(doc.blocks, 1, front[i]) end
      -- the title block is rebuilt above with DEN styles; keep Word's own empty
      doc.meta.subtitle = nil
      doc.meta.abstract = nil
      doc.meta.author = nil
      doc.meta.date = nil
      doc.meta.pagetitle = doc.meta.title
      doc.meta.title = nil
      return doc
    end,
  },
}
