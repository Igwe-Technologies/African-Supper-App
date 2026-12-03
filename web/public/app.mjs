import {topics} from './guide.mjs';
import {releasesEndpoint,verifiedReleases,noteSections} from './releases.mjs';
import {knownBuilds} from './release-history.mjs';

const el=id=>document.getElementById(id);
const h=value=>String(value??'').replace(/[&<>"']/g,ch=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[ch]));
let selected=topics[0];
let currentStep=0;
let query='';

function matchingTopics() {
  return topics.filter(topic=>[topic.name,topic.intro,...topic.steps.flatMap(x=>[x.title,x.text])].join(' ').toLowerCase().includes(query));
}
function renderTopics() {
  const matches=matchingTopics();
  const active=matches.find(t=>t.id===selected.id);
  if (!active && matches.length) { selected=matches[0]; currentStep=0; }
  el('topic-list').innerHTML=matches.map(topic=>`<button class="topic" type="button" data-topic="${topic.id}" aria-pressed="${topic.id===selected.id}"><span aria-hidden="true">${topic.icon}</span>${h(topic.name)}</button>`).join('');
  if (!matches.length) {
    el('guide-content').innerHTML='<p class="guide-empty" role="status">No guide topics match. Try chat, contacts, privacy or reminders.</p>';
    return;
  }
  renderLesson();
}
function renderLesson() {
  const lesson=selected.steps[currentStep];
  el('guide-content').innerHTML=`<article class="walkthrough" aria-labelledby="lesson-title">
    <div class="walkthrough-copy"><h3 id="lesson-title"><span aria-hidden="true">${selected.icon}</span> ${h(selected.name)}</h3><p class="intro">${h(selected.intro)}</p>
    <div class="step-nav" role="group" aria-label="Jump to a step">${selected.steps.map((s,i)=>`<button type="button" data-step="${i}" aria-label="Step ${i+1}. ${h(s.title)}"${i===currentStep?' aria-current="step"':''}>${i+1}</button>`).join('')}</div>
    <div class="step-copy" aria-live="polite"><p class="step-indicator">Step ${currentStep+1} of ${selected.steps.length}</p><h4>${h(lesson.title)}</h4><p>${h(lesson.text)}</p></div>
    <div class="buttons"><button class="button outline" type="button" data-delta="-1"${currentStep===0?' disabled':''}>Previous</button><button class="button" type="button" data-delta="1"${currentStep===selected.steps.length-1?' disabled':''}>Next step</button></div></div>
    <div class="demo" aria-hidden="true"><div class="demo-phone"><div class="demo-title"><img src="./echo-mark.webp" width="24" height="24" alt=""><strong>${h(lesson.screen)}</strong></div>${lesson.rows.map((r,i)=>`<div class="demo-row${i===lesson.active?' active':''}">${h(r)}</div>`).join('')}</div><p class="demo-caption">Interactive illustration of the Echo app</p></div>
    </article>`;
}
function showRelease(release) {
  el('android-login-notice').hidden = Number(release.build) !== 120;
  el('release-title').textContent=`Echo · Build ${release.build}`;
  const channel=release.prerelease?'Test release':'Release';
  const date=new Intl.DateTimeFormat('en-GB',{dateStyle:'medium',timeZone:'Africa/Freetown'}).format(new Date(release.date));
  el('release-info').textContent=`Android · ${(release.size/1048576).toFixed(1)} MB · ${date}`;
  el('release-channel').textContent=channel;
  el('release-channel').classList.toggle('stable',!release.prerelease);
  el('download-link').textContent=`Download Build ${release.build}`;
  el('download-link').href=release.url;
  el('release-notes').href=release.notes;
  el('digest').textContent=release.digest;
}
function showHistory(releases) {
  const format = new Intl.DateTimeFormat('en-GB', {dateStyle: 'medium', timeZone: 'Africa/Freetown'});
  el('release-history').innerHTML = releases.map((release, index) => {
    const sections = noteSections(release.body);
    return `<details class="release-entry"${index === 0 ? ' open' : ''}>
      <summary><strong>Build ${release.build}</strong><span>${h(format.format(new Date(release.date)))} · ${release.prerelease ? 'Test release' : 'Release'}</span></summary>
      <div class="release-entry-body">
        ${sections.length ? sections.map(section => `<h4>${h(section.title)}</h4><ul>${section.lines.map(line => `<li>${h(line)}</li>`).join('')}</ul>`).join('') : '<p>See this build’s release page for details.</p>'}
        <p><a href="${h(release.url)}">Download build ${release.build}</a> · <a href="${h(release.notes)}">Release page</a></p>
      </div>
    </details>`;
  }).join('');
}

async function checkRelease() {
  const knownRelease = knownBuilds[0];
  showRelease(knownRelease);
  showHistory(knownBuilds);
  try {
    const result = await fetch(releasesEndpoint, {
      headers: {accept: 'application/vnd.github+json'},
      signal: AbortSignal.timeout(8500),
    });
    if (!result.ok) throw Error('Release feed unavailable');
    const builds = verifiedReleases(await result.json());
    const newest = builds[0];
    if (!newest || newest.build < knownRelease.build) {
      el('release-status').textContent = 'Latest verified Android download from the official Echo website.';
      return;
    }
    showRelease(newest);
    const liveBuilds = new Map(knownBuilds.map(build => [build.build, build]));
    for (const build of builds) liveBuilds.set(build.build, build);
    showHistory([...liveBuilds.values()].sort((a, b) => b.build - a.build));
    el('release-status').textContent = newest.prerelease
      ? 'Latest Echo build in the official feed. This is a test release.'
      : 'Latest Echo build in the official feed.';
  } catch {
    el('release-status').textContent = 'Live release check unavailable. This is the last verified Android download.';
  }
}
el('topic-search').addEventListener('input',event=>{query=event.target.value.trim().toLowerCase();renderTopics();});
el('topic-list').addEventListener('click',event=>{
  const button=event.target.closest('button[data-topic]');
  if (!button) return;
  selected=topics.find(t=>t.id===button.dataset.topic);
  currentStep=0;
  renderTopics();
  el('topic-list').querySelector('[aria-pressed=true]')?.focus();
});
el('guide-content').addEventListener('click',event=>{
  const button=event.target.closest('button[data-step], button[data-delta]');
  if (!button) return;
  currentStep=button.dataset.step!==undefined?Number(button.dataset.step):currentStep+Number(button.dataset.delta);
  renderLesson();
  el('guide-content').querySelector('[aria-current=step]')?.focus();
});
renderTopics();
checkRelease();
