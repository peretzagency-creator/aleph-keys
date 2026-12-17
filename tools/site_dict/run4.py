import subprocess, os
os.chdir(os.path.dirname(os.path.abspath(__file__)))
jobs=[]
for lang,alpha,n in (('ru',"абвгдежзийклмнопрстуфхцчшщъыьэюяё",8),('uk',"абвгґдеєжзиіїйклмнопрстуфхцчшщьюя'ʼ",8),('en',"abcdefghijklmnopqrstuvwxyz'",4)):
    letters=[c for c in alpha if c not in "'ʼ"]
    for i in range(n):
        jobs.append(subprocess.Popen(['./enum',lang,alpha,'4',''.join(letters[i::n])],stdout=open(f'{lang}4_{i}.txt','w'),stderr=open(f'{lang}4_{i}.log','w')))
for j in jobs: j.wait()
print('done')
