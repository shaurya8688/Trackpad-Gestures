// The "Not Opened" walkthrough. Everything on screen is worked out from the time t, so it can pause and jump.
(function () {
  var root = document.getElementById('film'); if (!root) return;
  var $ = function (q) { return root.querySelector(q); }, all = function (q) { return [].slice.call(document.querySelectorAll(q)); };
  var END = 37, STEPS = [0, 7, 13, 20.5, 27, 32.5];
  // class on the screen: [from, to]
  var on = { launch: [2, 2.6], warn: [2.6, 9.6], nobin: [5.2, 9.6], open: [11.2, 31.6], priv: [13.6, 32], down: [15.6, 25.8], offer: [16.4, 25.8], sure: [19.8, 21.9], touch: [22, 24.2], ask: [25.2, 31.6], granted: [28.8, 31.6], live: [30.4, 99], menu: [33.6, 99] };
  var at = [[0, '.f-app', .3], [1.9, '.f-app'], [2.9, '.b-done', 1.6], [5.4, '.b-bin'], [7.4, '.b-done'], [10, '.d-set'], [12.4, '.s-priv'], [14.4, '.s-body'], [17.2, '.b-any'], [20.4, '.b-any2'], [22.4, '.b-touch'], [25.6, '.b-sw'], [31.8, '.m-icon'], [35, '.m-set']];
  var clicks = [1.95, 2.25, 9.3, 10.9, 13.4, 19.4, 21.6, 23.7, 28.5, 33.3];
  var say = [[0, 'You open Trackpad Gestures for the first time.'], [2.8, 'Your Mac says “Not Opened”. Do not worry, this is normal.'], [5.4, 'Do not click Move to Bin. That deletes the app.'], [7.2, 'Click Done.'], [10, 'Open System Settings.'], [12.6, 'Choose Privacy & Security.'], [15, 'Scroll down to Security.'], [17.4, 'Next to Trackpad Gestures, click Open Anyway.'], [20.4, 'Click Open Anyway once more.'], [22, 'Use Touch ID or type your password.'], [25.4, 'Now switch on Accessibility, so gestures can work.'], [31.6, 'Look for ◉ at the top of your screen.'], [33.8, 'Done. Your Mac will not ask again.']];
  var screen = $('.screen'), ptr = $('.ptr'), cap = $('.cap'), bar = $('input'), btn = $('.go'), big = $('.big'), tim = $('.time'), t = 0, run = false, last = 0, lastCap = '', lis = all('#film-steps button');
  function find(list) { var r = list[0]; for (var i = 0; i < list.length; i++) if (list[i][0] <= t) r = list[i]; return r; }
  function draw(jump) {
    for (var k in on) screen.classList.toggle(k, t >= on[k][0] && t < on[k][1]);
    var p = find(at), e = $(p[1]), a = screen.getBoundingClientRect(), z = a.width / 960, b = e.getBoundingClientRect();
    if (!b.width && p[1] === '.m-set') b = $('.m-icon').getBoundingClientRect();
    var x = (b.left - a.left + b.width * (p[1] === '.s-body' ? .8 : /b-|m-set|s-priv/.test(p[1]) && b.width > 60 * z ? .9 : .6)) / z, y = (b.top - a.top + b.height * (p[1] === '.s-body' ? .4 : /b-(touch|sw)/.test(p[1]) ? .95 : /b-/.test(p[1]) ? .9 : .7)) / z;
    ptr.style.transitionDuration = jump ? '0s' : '.9s'; ptr.style.transform = 'translate(' + x + 'px,' + y + 'px)';
    ptr.classList.toggle('hit', clicks.some(function (c) { return t >= c && t < c + .28; }));
    var c = find(say)[1]; if (c !== lastCap) { lastCap = c; cap.textContent = c; }
    bar.value = t; bar.style.setProperty('--p', t / END * 100 + '%'); tim.textContent = '0:' + ('0' + Math.floor(t)).slice(-2) + ' / 0:' + END;
    var n = 0; STEPS.forEach(function (s, i) { if (t >= s) n = i; }); lis.forEach(function (l, i) { l.setAttribute('aria-current', i === n ? 'step' : 'false'); });
  }
  function set(v) { run = v; btn.textContent = v ? 'Pause' : t >= END ? 'Play again' : 'Play'; root.classList.toggle('on', v || t > 0); if (v) { last = performance.now(); requestAnimationFrame(tick); } }
  function tick(n) { if (!run) return; t += Math.min(.1, (n - last) / 1000); last = n; if (t >= END) { t = END; draw(); set(false); return; } draw(); requestAnimationFrame(tick); }
  function toggle() { if (!run && t >= END) t = 0; draw(true); set(!run); }
  btn.onclick = toggle; big.onclick = toggle; screen.onclick = function () { if (root.classList.contains('on')) toggle(); };
  bar.max = END; bar.oninput = function () { t = +bar.value; draw(true); root.classList.add('on'); btn.textContent = run ? 'Pause' : 'Play'; };
  lis.forEach(function (l, i) { l.onclick = function () { t = STEPS[i] + .01; draw(true); set(true); if (innerWidth < 1000) root.scrollIntoView({ block: 'center' }); }; });
  function fit() { root.style.setProperty('--z', $('.frame').clientWidth / 960); draw(true); }
  addEventListener('resize', fit); fit();
  new IntersectionObserver(function (e) { if (!e[0].isIntersecting && run) set(false); }).observe(root);
  // after pressing Download, point to the fix
  var note = document.getElementById('note');
  all('a[href*="/releases/download/"]').forEach(function (a) { a.addEventListener('click', function () { note.hidden = false; }); });
  note.querySelector('button').onclick = function () { note.hidden = true; };
  note.querySelector('a').onclick = function () { note.hidden = true; t = 0; draw(true); set(true); };
  window.__film = function (v) { t = v; root.classList.add('on'); draw(true); };
})();
