# 根据系统实际睡眠和唤醒事件配对，闹钟预约只在时间吻合时附注。
function seconds(d,t, a,b,year,month){
 split(d,a,"-"); split(t,b,":"); year=a[1]; month=a[2]+0
 if(month<3){year--;month+=12}
 return (365*year+int(year/4)-int(year/100)+int(year/400)+int((153*(month-3)+2)/5)+a[3])*86400+b[1]*3600+b[2]*60+b[3]
}
function pct(line){
 if(!match(line,/Charge: *[0-9]+%/)) return -1
 return substr(line,RSTART+7,RLENGTH-8)+0
}
{
 ts=$1" "$2
 if(ts<start || (end!="" && ts>end)) next
 t=seconds($1,$2)
}
$4=="Sleep" && /Entering Sleep state/ {
 if(!first){ first=t; initial=pct($0) }
 if(background){ darksecs+=t-background; background=0 }
 alarm=""; planned=0; sleeping=t
 print $0
}
$4=="Wake" && $5=="Requests" && sleeping {
 if(match($0,/\[\*process=[^]]+\]/)){
  alarm=substr($0,RSTART,RLENGTH)
  at=index(alarm,"wakeAt=")
  if(at) planned=seconds(substr(alarm,at+7,10),substr(alarm,at+18,8))
 }
}
$4=="Wake" && /DarkWake to FullWake/ && background {
 darksecs+=t-background; background=0; last=t; final=pct($0); print $0; next
}
($4=="DarkWake" || $4=="Wake") && /from / && sleeping {
 total+=t-sleeping; sleeping=0; last=t; final=pct($0)
 if($4=="DarkWake"){dark++;background=t}
 print $0
 if(alarm!="" && /rtc/ && planned>=t-3 && planned<=t+3) print "  matched schedule: " alarm
 alarm=""
}
END{
 zh = (lang == "zh")
 if(!first || !last){
  print (zh ? "没有完整的睡眠与唤醒记录" : "No complete sleep and wake records found")
  exit
 }
 if(zh){
  printf "实际睡眠 %d 秒，后台唤醒 %d 次，已配对后台活动 %d 秒\n",total,dark,darksecs
  if(initial>=0 && final>=0 && last>first)
  printf "首次入睡到最后唤醒（含后台活动，系统读数可能滞后） %d%% -> %d%%，减少 %d 个百分点，平均 %.2f 个百分点/小时\n",initial,final,initial-final,(initial-final)*3600/(last-first)
 } else {
  printf "Actual sleep %ds, dark wakes %d, paired background activity %ds\n",total,dark,darksecs
  if(initial>=0 && final>=0 && last>first)
  printf "First sleep to last wake (including background activity; charge readings may lag): %d%% -> %d%%, delta -%d%%, avg %.2f%%/h\n",initial,final,initial-final,(initial-final)*3600/(last-first)
 }
}
