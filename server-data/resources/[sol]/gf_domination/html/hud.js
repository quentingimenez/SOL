const $ = id => document.getElementById(id);
const letters = ['A','B','C'];
const flags = letters.map(letter => {
  const node=document.createElement('div');
  node.textContent=letter;
  $('flags').appendChild(node);
  return node;
});
window.addEventListener('message',({data:s})=>{
  if(s.hide) { document.body.hidden=true; return; }
  if(!s.flags) return;
  document.body.hidden=false;
  const team=id=>!id?'neutral':id===s.team?'ally':'enemy';
  s.flags.forEach((f,i)=>{
    const node=flags[i];
    node.className='flag '+team(f.owner)+(f.contested?' hot':'');
    node.style.setProperty('--capture',f.team===s.team?'#52bcff':'#ff5366');
    node.style.setProperty('--progress',100*f.progress/s.ticks+'%');
  });
  $('goal').textContent='/ '+s.target;
  document.querySelectorAll('section').forEach((el,i)=>{
    const n=s.scores[i?2-s.team:s.team-1];
    el.querySelector('b').textContent=n;
    el.querySelector('i').style.width=Math.min(100,100*n/s.target)+'%';
  });
  const f=s.flags[s.zone-1];
  $('status').textContent=s.winner!=null?'':s.respawn?'RETOUR DANS '+s.respawn+' S':
    s.countdown>0?'DÉBUT DANS '+s.countdown+' S':!f?'':letters[s.zone-1]+'  /  '+
    (f.contested?'CONTESTÉ':f.owner===s.team?'DÉFENSE':(f.team && f.team!==s.team?'REPRISE  ':'CAPTURE  ')+Math.round(100*f.progress/s.ticks)+' %');
  $('result').className=team(s.winner);
  $('result').textContent=s.winner==null?'':s.winner===0?'PARTIE ANNULÉE':s.winner===s.team?'VICTOIRE':'DÉFAITE';
});
