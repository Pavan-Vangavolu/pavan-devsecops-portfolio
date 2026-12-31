const panel = document.getElementById('panel');
const esc = s => String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

function render(section, d) {
  if (section === 'profile') return `
    <h2>${esc(d.name)}</h2><p class="tag">${esc(d.headline)}</p>
    <p>${esc(d.summary)}</p>
    <ul class="facts">
      <li><b>Location</b> ${esc(d.location)}</li><li><b>Experience</b> ${esc(d.experience)}</li>
      <li><b>Availability</b> ${esc(d.availability)}</li>
      <li><b>Email</b> <a href="mailto:${esc(d.email)}">${esc(d.email)}</a></li>
      <li><b>LinkedIn</b> <a href="${esc(d.linkedin)}" rel="noopener">pavan-kumar-v</a></li>
      <li><b>GitHub</b> <a href="${esc(d.github)}" rel="noopener">Pavan-Vangavolu</a></li>
    </ul>`;
  if (section === 'skills') return `<h2>${esc(d.title)}</h2>` + d.groups.map(g =>
    `<h3>${esc(g.label)}</h3><div class="chips">${g.items.map(i => `<span>${esc(i)}</span>`).join('')}</div>`).join('');
  if (section === 'experience') return `
    <h2>${esc(d.employer)}</h2>
    <p class="tag">${esc(d.designation)} · ${esc(d.period)}</p>
    <p>${esc(d.actual_work)}.</p><ul>${d.highlights.map(h => `<li>${esc(h)}</li>`).join('')}</ul>`;
  if (section === 'projects') return `<h2>${esc(d.title)}</h2>` + d.items.map(p =>
    `<h3>${esc(p.name)} <small>${esc(p.period)}</small></h3><ul>${p.points.map(x => `<li>${esc(x)}</li>`).join('')}</ul>`).join('')
    + `<p class="tag">${esc(d.education)}</p>`;
  return '<p>Unknown section.</p>';
}

async function load(section) {
  document.querySelectorAll('.icons button').forEach(b =>
    b.classList.toggle('active', b.dataset.section === section));
  panel.innerHTML = '<p class="hint">Calling ' + section + '-service…</p>';
  try {
    const r = await fetch('/api/' + section);
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const body = await r.json();
    panel.innerHTML = render(section, body.data) +
      `<p class="pod">Served by pod <code>${esc(body.pod)}</code> (${esc(body.service)}-service) · data from PostgreSQL</p>`;
  } catch (e) {
    panel.innerHTML = `<p class="hint">Could not reach ${section}-service (${esc(e.message)}). Check the pod: <code>kubectl get pods</code></p>`;
  }
}

document.querySelectorAll('.icons button').forEach(b =>
  b.addEventListener('click', () => load(b.dataset.section)));
load('profile');
