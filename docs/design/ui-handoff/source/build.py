import sys,re,os
base='/home/claude/canvas'
css=open(base+'/theme.css').read()
parts={n[:-5]:open(base+'/parts/'+n).read().strip() for n in os.listdir(base+'/parts')}
for name in sys.argv[1:]:
    src=open(base+'/src/'+name).read()
    src=src.replace('/*@THEME@*/',css.strip()).replace('/*@MOB@*/',open(base+'/mob.css').read().strip())
    src=re.sub(r'<!--@SIDE:(\w+)@-->',lambda m:parts['SIDE'].replace('{{S.','{{'+m.group(1)+'.'),src)
    src=re.sub(r'<!--@(\w+)@-->',lambda m:parts[m.group(1)],src)
    open(base+'/project/'+name,'w').write(src)
    print(name,len(src))
