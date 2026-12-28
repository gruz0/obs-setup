// The badges viewers see. Only when streaming: a recording has no chat and no delay.
// stream-info.js says which, and how long the delay is.
const BADGES = !window.STREAM?.live ? [] : [
    ...(window.STREAM.delay ? [['delay', window.STREAM.delay + ' s']] : []),
    ['chat', 'say hi'],
    ['audience', '18+'],
];

function badge(parts) {
    const element = Object.assign(document.createElement('span'), { className: 'badge' });
    element.append(...parts.map(textContent => Object.assign(document.createElement('span'), { textContent })));
    return element;
}

for (const row of document.querySelectorAll('.badges')) row.append(...BADGES.map(badge));

// Under the small camera, delay and chat take the name tag's place. Both only just fit its
// width, so 18+ stays on the full pages.
const tag = document.querySelector('.tag');
if (tag && BADGES.length) {
    tag.classList.add('bare');
    tag.replaceChildren(...BADGES.filter(([label]) => label !== 'audience').map(badge));
}
