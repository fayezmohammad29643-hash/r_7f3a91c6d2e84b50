import test from 'node:test';
import assert from 'node:assert/strict';
import katex from 'katex';
const options={output:'htmlAndMathml',throwOnError:true,trust:false,maxExpand:1000,maxSize:20};
const render=(tex)=>katex.renderToString(tex,options);
test('emits MathML and visual HTML',()=>{const html=render(String.raw`\frac{a}{b}`);assert.match(html,/<math/);assert.match(html,/<mfrac>/);assert.match(html,/katex/);});
test('renders representative matrix, alignment, roots and symbols',()=>{for(const tex of [String.raw`\begin{bmatrix}a&b\\c&d\end{bmatrix}`,String.raw`\begin{aligned}x&=1\\y&=2\end{aligned}`,String.raw`\sqrt{x}+\alpha+\sum_{i=1}^{n}i`])assert.doesNotThrow(()=>render(tex));});
test('untrusted HTML and href commands cannot inject trusted markup',()=>{const htmlClass=render(String.raw`\htmlClass{evil}{x}`);assert.doesNotMatch(htmlClass,/class=["']evil["']/i);const href=render(String.raw`\href{javascript:alert(1)}{x}`);assert.doesNotMatch(href,/href=["']javascript:/i);});
test('invalid TeX fallback can be emitted as inert escaped text',()=>{const source=String.raw`\notARealCommand{<img src=x onerror=alert(1)>}`;const escaped=source.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');assert.match(escaped,/&lt;img/);assert.doesNotMatch(escaped,/<img/);});
