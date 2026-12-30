import katex from 'katex';
import 'katex/dist/katex.min.css';
import './main.css';
const input=document.querySelector('#expression');
const output=document.querySelector('#output');
const status=document.querySelector('#status');
function render(){const node=document.createElement('span');try{katex.render(input.value,node,{displayMode:true,output:'htmlAndMathml',throwOnError:true,trust:false,maxExpand:1000,maxSize:20,strict:'warn'});output.replaceChildren(node);status.textContent='Rendered successfully.';}catch(error){if(!(error instanceof katex.ParseError))throw error;const source=document.createElement('code');source.textContent=input.value;output.replaceChildren(source);status.textContent='Invalid TeX; source shown as inert text.';}}
document.querySelector('#render').addEventListener('click',render);render();
