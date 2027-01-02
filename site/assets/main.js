// JMusic TV landing page — small progressive enhancements, no dependencies.
(function () {
  'use strict';

  var reduced = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;

  // 1) Copy-to-clipboard for install commands.
  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text);
    }
    return new Promise(function (resolve, reject) {
      try {
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.setAttribute('readonly', '');
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        var ok = document.execCommand('copy');
        document.body.removeChild(ta);
        ok ? resolve() : reject(new Error('copy failed'));
      } catch (e) {
        reject(e);
      }
    });
  }

  Array.prototype.forEach.call(document.querySelectorAll('.copy-btn[data-copy]'), function (btn) {
    btn.addEventListener('click', function () {
      var target = document.querySelector(btn.getAttribute('data-copy'));
      if (!target) return;
      var label = btn.querySelector('.copy-label') || btn;
      copyText(target.textContent.trim()).then(function () {
        label.textContent = '已复制';
        btn.classList.add('is-done');
      }, function () {
        label.textContent = '请手动复制';
      }).then(function () {
        window.setTimeout(function () {
          label.textContent = '复制';
          btn.classList.remove('is-done');
        }, 1600);
      });
    });
  });

  // 2) Reveal-on-scroll. Elements are only hidden after JS adds the class,
  //    so the page is fully readable without JS or with reduced motion.
  if (!reduced && 'IntersectionObserver' in window) {
    var targets = document.querySelectorAll('.card, .steps > li, .spec, .faq details, .section-head, .en-copy, .en-side');
    Array.prototype.forEach.call(targets, function (el, i) {
      el.classList.add('reveal');
      el.style.transitionDelay = (i % 4) * 45 + 'ms';
    });
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (entry) {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-in');
          io.unobserve(entry.target);
        }
      });
    }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
    Array.prototype.forEach.call(targets, function (el) { io.observe(el); });
  }

  // 3) Hero mockup: gently cycle the lyric-pick state on the Now Playing page
  //    so the waterfall shows both states (idle and picking a line).
  var np = document.querySelector('.np');
  if (np && !reduced) {
    window.setInterval(function () {
      np.classList.toggle('lyrics-pick');
    }, 4200);
  }

  // 4) FAQ: keep it an accordion (one open at a time) on small screens only.
  var faq = document.querySelector('.faq');
  if (faq) {
    faq.addEventListener('toggle', function (e) {
      var d = e.target;
      if (!d.open || typeof d.open !== 'boolean') return;
      if (window.matchMedia('(max-width: 720px)').matches) {
        Array.prototype.forEach.call(faq.querySelectorAll('details[open]'), function (other) {
          if (other !== d) other.open = false;
        });
      }
    }, true);
  }
})();
