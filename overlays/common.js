// Shared by the pages: the links, and today's topic from stream-info.js.
const LINKS = [
    ['website', 'alexkadyrov.com'],
    ['product', 'say42.com'],
    ['threads', '@alexkadyrovcom'],
    ['x', '@alexkadyrovcom'],
];
for (const list of document.querySelectorAll('.links')) {
    for (const [name, value] of LINKS) {
        list.append(Object.assign(document.createElement('dt'), { textContent: name }),
                    Object.assign(document.createElement('dd'), { textContent: value }));
    }
}

// The title is shrunk until it fits its box, so a long one never spills over.
document.fonts.ready.then(() => {
    for (const heading of document.querySelectorAll('[data-topic]')) {
        heading.textContent = (window.STREAM && window.STREAM.title) || 'Live (vibe-)coding and experiments';
        let size = Number(heading.dataset.size);
        heading.style.fontSize = size + 'px';
        while (size > 48 && (heading.scrollHeight > Number(heading.dataset.height)
                             || heading.scrollWidth > heading.clientWidth)) {
            heading.style.fontSize = (size -= 4) + 'px';
        }
    }
});
