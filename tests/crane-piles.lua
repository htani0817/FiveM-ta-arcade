load(SOURCES['shared/crane_physics.lua'],'phys')()
local P,G=CranePhysics,CranePhysics.Geo
local got,seed,out=0,0,{}
while got<8 do
  seed=seed+1 math.randomseed(seed)
  local f,n={},0
  while n<G.count do
    local x=G.x0+.06+math.random()*(G.x1-G.x0-.12); local y=G.y0+.06+math.random()*(G.y1-G.y0-.12)
    if not (x<G.chuteX+.07 and y<G.chuteY+.07) then
      n=n+1 local k=(n-1)*7
      f[k+1],f[k+2],f[k+3]=x,y,G.floor+.07+(n-1)*0.05
      local q,l={},0 for j=1,4 do q[j]=math.random()*2-1 l=l+q[j]^2 end l=math.sqrt(l)
      for j=1,4 do f[k+3+j]=q[j]/l end
    end
  end
  local st=P.new(f) for i=1,G.count do P.wake(st,i) end
  local s=0 while P.anyAwake(st) and s<1500 do P.settle(st) s=s+1 end
  local ok=not P.anyAwake(st) and P.valid(P.pack(st))
  if ok then got=got+1 local t={} for i,v in ipairs(P.pack(st)) do t[i]=(('%.4f'):format(v)):gsub('0+$',''):gsub('%.$','.0'):gsub('^(-?)0%.','%1.') end
    out[#out+1]='    { '..table.concat(t,',')..' },' end
end
print('-- ta-arcade のクレーンゲーム: 台を置いたとき・積み直したときのカプセルの並び（位置と向き）。tests/crane-piles.lua で作る。手で直さない\nCranePiles = {\n'..table.concat(out,'\n')..'\n}')
