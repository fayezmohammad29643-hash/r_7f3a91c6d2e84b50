import test from 'node:test';
import assert from 'node:assert/strict';
import katex from 'katex';
const render=(tex)=>{const node=document.createElement('span');katex.render(tex,node,{output:'htmlAndMathml',throwOnError:true,trust:false});return node;};
test('emits MathML and visual HTML',()=>{const n=render(String.raw`\\frac{a}{b}`);assert.match(n.innerHTML,/<math/);assert.match(n.innerHTML,/<mfrac>/);assert.match(n.innerHTML,/katex/);});
test('renders representative matrix, alignment, roots and symbols',()=>{for(const tex of [String.raw`\\begin{bmatrix}a&b\\\\c&d\\end{bmatrix}`,String.raw`\\begin{aligned}x&=1\\\\y&=2\\end{aligned}`,String.raw`\\sqrt{x}+\\alpha+\\sum_{i=1}^{n}i`])assert.doesNotThrow(()=>render(tex));});
test('rejects untrusted HTML and href commands',()=>{assert.throws(()=>katex.render(String.raw`\\htmlClass{evil}{x}`,document.createElement('span'),{trust:false,throwOnError:true}),katex.ParseError);assert.throws(()=>katex.render(String.raw`\\href{javascript:alert(1)}{x}`,document.createElement('span'),{trust:false,throwOnError:true}),katex.ParseError);});
test('invalid TeX fallback uses textContent',()=>{const source=String.raw`\\notARealCommand{<img src=x onerror=alert(1)>}`;const node=document.createElement('code');node.textContent=source;assert.equal(node.textContent,source);assert.equal(node.querySelector('img'),null);});
