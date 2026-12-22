const $ = id => document.getElementById(id);
const letters = ['A','B','C'];
const flags = letters.map(letter => {
  const node=document.createElement('div');
  node.textContent=letter;
  $('flags').appendChild(node);
  return node;
});
const markers = letters.map(letter => {
  const marker=document.createElement('div');
  marker.textContent=letter;
  marker.hidden=true;
  document.body.appendChild(marker);
  return {node:marker};
});
const scores = Array.from(document.querySelectorAll('section'), el => ({
  value: el.querySelector('b'), bar: el.querySelector('i')
}));
const goal = $('goal'), statusLine = $('status'), result = $('result');
function text(node, value) {
  if (node.textContent !== String(value)) node.textContent = value;
}
function variable(node, key, value) {
  if (node.style.getPropertyValue(key) !== value) node.style.setProperty(key, value);
}
// Conserver les valeurs numériques : le navigateur arrondit les pourcentages CSS.
// Au redimensionnement, la même position peut recouvrir la ligne de tir.
let positions;
function project() {
  const width=innerWidth, height=innerHeight;
  for (let i=0; i<markers.length; i++) {
    const marker=markers[i], node=marker.node, p=positions[i];
    if (node.hidden !== !p) node.hidden=!p;
    if (!p) continue;
    if (marker.x===p.x && marker.y===p.y && marker.width===width && marker.height===height) continue;
    if (marker.x!==p.x) node.style.left=p.x*100+'%';
    if (marker.y!==p.y) node.style.top=p.y*100+'%';
    marker.x=p.x;
    marker.y=p.y;
    marker.width=width;
    marker.height=height;
    const distance=Math.hypot((p.x-.5)*width,(p.y-.5)*height);
    const opacity=Math.max(0,Math.min(1,(distance-height*.032)/(height*.022)));
    if (marker.opacity!==opacity) {
      node.style.opacity=String(opacity);
      marker.opacity=opacity;
    }
  }
}
window.addEventListener('resize',()=>{ if (positions) project(); });
window.addEventListener('message',({data:s})=>{
  if(s.hide) {
    positions=null;
    if (!document.body.hidden) document.body.hidden=true;
    for (const {node} of markers) if (!node.hidden) node.hidden=true;
    return;
  }
  if(s.positions) {
    positions=s.positions;
    project();
  }
  if(!s.flags) return;
  if (document.body.hidden) document.body.hidden=false;
  const team=id=>!id?'neutral':id===s.team?'ally':'enemy';
  s.flags.forEach((f,i)=>{
    const camp=team(f.owner);
    const marker=markers[i].node;
    const objective='objective '+camp+(f.contested?' disputed':'');
    if (marker.className !== objective) marker.className=objective;
    const node=flags[i];
    const cls='flag '+camp+(f.contested?' hot':'');
    if (node.className !== cls) node.className=cls;
    variable(node,'--capture',f.team===s.team?'#52bcff':'#ff5366');
    variable(node,'--progress',100*f.progress/s.ticks+'%');
  });
  text(goal, '/ '+s.target);
  scores.forEach(({value,bar},i)=>{
    const n=s.scores[i?2-s.team:s.team-1];
    const width=Math.min(100,100*n/s.target)+'%';
    text(value,n);
    if (bar.style.width !== width) bar.style.width=width;
  });
  const f=s.flags[s.zone-1];
  text(statusLine, s.winner!=null?'':s.respawn?'RETOUR DANS '+s.respawn+' S':
    s.countdown>0?'DÉBUT DANS '+s.countdown+' S':!f?'':letters[s.zone-1]+'  /  '+
    (f.contested?'CONTESTÉ':f.owner===s.team?'DÉFENSE':(f.team && f.team!==s.team?'REPRISE  ':'CAPTURE  ')+Math.round(100*f.progress/s.ticks)+' %'));
  const outcome = team(s.winner);
  if (result.className !== outcome) result.className=outcome;
  text(result, s.winner==null?'':s.winner===0?'PARTIE ANNULÉE':s.winner===s.team?'VICTOIRE':'DÉFAITE');
});
