#!/usr/bin/env python3
"""Extrai todos os .rpa (Ren'Py), .pck (Godot) e os .bin do Dandy Boy Adventures de UM jogo e mantem so imagem/video.
Uso: extract_media.py <pasta_do_jogo> <pasta_de_saida>
Saida: <saida>/game (estrutura original) e <saida>/all (tudo junto, plano)."""
import sys, os, io, re, zlib, pickle, shutil, struct

MEDIA = {'.png', '.jpg', '.jpeg', '.webp', '.gif', '.bmp', '.avif',
         '.webm', '.mp4', '.mkv', '.avi', '.ogv', '.mov', '.mpg', '.mpeg', '.m4v', '.flv'}

class Safe(pickle.Unpickler):
    def find_class(self, module, name):
        raise pickle.UnpicklingError(f"blocked {module}.{name}")

def is_media(name):
    return os.path.splitext(name)[1].lower() in MEDIA

def save(game_out, rel, data_or_path):
    dest = os.path.normpath(os.path.join(game_out, rel))
    if not dest.startswith(game_out + os.sep):
        return False
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    if isinstance(data_or_path, bytes):
        with open(dest, 'wb') as o: o.write(data_or_path)
    else:
        shutil.copy2(data_or_path, dest)
    return True

def read_rpa(path, game_out):
    n = 0
    with open(path, 'rb') as f:
        h = f.readline().split()
        if not h or h[0] not in (b'RPA-3.0', b'RPA-3.2'):
            print(f"  ! formato nao suportado: {path}"); return 0
        key = 0
        for k in h[2:]: key ^= int(k, 16)
        f.seek(int(h[1], 16))
        index = Safe(io.BytesIO(zlib.decompress(f.read()))).load()
        for name, entries in index.items():
            if isinstance(name, bytes): name = name.decode('utf-8', 'replace')
            if not is_media(name): continue
            data = b''
            for e in entries:
                off, length = e[0] ^ key, e[1] ^ key
                prefix = e[2] if len(e) > 2 else b''
                if isinstance(prefix, str): prefix = prefix.encode('latin1')
                f.seek(off)
                data += prefix + f.read(length - len(prefix))
            n += save(game_out, name, data)
    return n

def read_pck(path, game_out):
    """Godot .pck (formatos 1-3). Texturas .ctex (webp/png) viram arquivos de imagem."""
    n = 0
    with open(path, 'rb') as f:
        if f.read(4) != b'GDPC':
            print(f"  ! pck invalido: {path}"); return 0
        fmt = struct.unpack('<I', f.read(4))[0]
        if fmt > 3:
            print(f"  ! pck formato {fmt} nao suportado: {path}"); return 0
        f.read(12)                                   # versao da engine
        flags, base, diroff = 0, 0, 0
        if fmt >= 2:
            flags = struct.unpack('<I', f.read(4))[0]
            base, diroff = struct.unpack('<QQ', f.read(16))
            if flags & 1:
                print(f"  ! pck com diretorio criptografado: {path}"); return 0
            f.seek(diroff)
        else:
            f.read(64)
        count = struct.unpack('<I', f.read(4))[0]
        files = {}
        for _ in range(count):
            ln = struct.unpack('<I', f.read(4))[0]
            name = f.read(ln).rstrip(b'\0').decode('utf-8', 'replace')
            off, size = struct.unpack('<QQ', f.read(16))
            f.read(16)                               # md5
            fl = struct.unpack('<I', f.read(4))[0] if fmt >= 2 else 0
            if name.startswith('res://'): name = name[6:]
            files[name] = (off + (base if fmt >= 2 else 0), size, fl)

        def get(name):
            off, size, _ = files[name]
            f.seek(off); return f.read(size)

        # ctex -> caminho original, via arquivos .import
        src_of = {}
        for name in files:
            if name.endswith('.import'):
                txt = get(name).decode('utf-8', 'replace')
                p = re.search(r'^path="res://([^"]+\.ctex)"', txt, re.M)
                s = re.search(r'^source_file="res://([^"]+)"', txt, re.M)
                if p: src_of[p.group(1)] = s.group(1) if s else name[:-len('.import')]

        for name, (off, size, fl) in files.items():
            if fl & 1: continue                      # criptografado
            if name.endswith('.ctex'):
                d = get(name)
                if d[:4] != b'GST2' or len(d) < 56: continue
                kind = struct.unpack('<I', d[36:40])[0]
                if kind not in (1, 2): continue      # so png/webp embutido
                ext = '.png' if kind == 1 else '.webp'
                orig = src_of.get(name) or re.sub(r'^\.godot/imported/|-[0-9a-f]{32}\.ctex$', '', name)
                rel = os.path.splitext(orig)[0] + ext
                if os.path.exists(os.path.join(game_out, rel)):
                    rel = orig + ext                  # evita sobrescrever (a.png vs a.jpg)
                psz = struct.unpack('<I', d[52:56])[0]
                n += save(game_out, rel, d[56:56 + psz])
            elif is_media(name) and not name.startswith('.godot/'):
                n += save(game_out, name, get(name))
    return n

DANDY_C = r'''#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <pthread.h>
#include <sys/uio.h>
#include <time.h>
#include <stdint.h>
static char OUT[600];
static uint32_t T[256];
static void mk(){for(uint32_t n=0;n<256;n++){uint32_t c=n;for(int k=0;k<8;k++)c=c&1?0xedb88320u^(c>>1):c>>1;T[n]=c;}}
static uint32_t crc(const unsigned char*b,size_t n){uint32_t c=0xffffffffu;for(size_t i=0;i<n;i++)c=T[(c^b[i])&255]^(c>>8);return c^0xffffffffu;}
static uint32_t be(const unsigned char*p){return(p[0]<<24)|(p[1]<<16)|(p[2]<<8)|p[3];}
static int seen_n;static uint32_t seen[100000];
static size_t validate(const unsigned char*b,size_t avail){
    size_t p=8;
    while(p+12<=avail){uint32_t ln=be(b+p);if(ln>(1u<<28)||p+12+(size_t)ln>avail)return 0;
        if(crc(b+p+4,4+ln)!=be(b+p+8+ln))return 0;
        int iend=!memcmp(b+p+4,"IEND",4);p+=12+ln;if(iend)return p;}
    return 0;}
static void*scanner(void*a){
    mk();{const char*o=getenv("DANDY_OUT");if(!o)return 0;snprintf(OUT,sizeof OUT,"%s/",o);}unsigned char*buf=malloc(64<<20);int found=0;
    static const unsigned char SIG[16]={0x89,'P','N','G',13,10,26,10,0,0,0,13,'I','H','D','R'};
    for(int pass=0;pass<400;pass++){
        FILE*m=fopen("/proc/self/maps","r");if(!m)break;char line[600];
        struct{unsigned long a,b;}rg[4096];int nr=0;
        while(fgets(line,600,m)&&nr<4096){unsigned long lo,hi;char pr[8];char path[512]="";
            if(sscanf(line,"%lx-%lx %7s %*s %*s %*s %511s",&lo,&hi,pr,path)<3)continue;
            if(pr[0]!='r'||pr[3]=='s')continue;if(hi-lo<16384||hi-lo>(1ul<<30))continue;
            if(strncmp(path,"/dev/",5)==0||strstr(path,".so")||strstr(path,"nvidia"))continue;
            rg[nr].a=lo;rg[nr].b=hi;nr++;}
        fclose(m);
        for(int r=0;r<nr;r++){
            for(unsigned long off=rg[r].a;off<rg[r].b;off+=(32<<20)){
                size_t len=rg[r].b-off;if(len>(64<<20))len=64<<20;
                struct iovec l={buf,len},rr={(void*)off,len};
                ssize_t n=process_vm_readv(getpid(),&l,1,&rr,1,0);if(n<=0)continue;
                unsigned char*p=buf;size_t left=n;
                while(left>=16){unsigned char*q=memchr(p,0x89,left-15);if(!q)break;
                    if(!memcmp(q,SIG,16)){size_t e=validate(q,buf+n-q);
                        if(e){uint32_t h=crc(q,e);int dup=0;for(int i=0;i<seen_n;i++)if(seen[i]==h){dup=1;break;}
                            if(!dup&&seen_n<100000){seen[seen_n++]=h;char fn[300];snprintf(fn,300,"%s%08x.png",OUT,h);FILE*f=fopen(fn,"wb");if(f){fwrite(q,1,e,f);fclose(f);}found++;}}}
                    left-=(q+1-p);p=q+1;}
            }
        }
        struct timespec ts={0,100000000};nanosleep(&ts,0);
    }
    return 0;}
__attribute__((constructor)) static void init(){
    char c[256];FILE*f=fopen("/proc/self/cmdline","r");if(!f)return;size_t n=fread(c,1,255,f);fclose(f);c[n]=0;
    if(!memmem(c,n,"Dandy.exe",9))return;
    pthread_t t;pthread_create(&t,0,scanner,0);pthread_detach(t);}
'''

def dec(raw):
    return bytes((b - 9 * (i >> 8)) & 255 for i, b in enumerate(raw))

def table_rows(raw):
    """[(nome, inicio)] em ordem; inicio None quando o decode da tabela veio errado."""
    import re
    fl = len(raw)
    cnt = struct.unpack_from('<I', dec(raw[:64]), 0x17)[0]
    first = 8 + cnt * 64
    d = dec(raw[:first + 800])
    rows = []
    for m in re.finditer(rb'(?<![\x20-\x7e])([\x20-\x7e]{3,47})(\x00{6,})', d[0x1f:first]):
        q = 0x1f + m.end()
        off, size = struct.unpack_from('<II', d, q + 8)
        ok = first <= off < fl and 0 < size <= fl - off
        rows.append([m.group(1).decode(), off if ok else None, size if ok else None])
    # inicio das invalidas = fim da anterior valida
    prev_end = first
    for r in rows:
        if r[1] is None: r[1] = prev_end
        prev_end = r[1] + (r[2] or 0)
    return rows

SIG = b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR'

def locate(raw, pngs):
    """posicao fisica de cada PNG no .bin (assinatura + u32 de tamanho com a mesma chave).
    Retorna lista ordenada de (pos, arquivo|None)."""
    rd = bytes((raw[i + 1] - raw[i]) & 255 for i in range(len(raw) - 1))
    pat = bytes((SIG[i + 1] - SIG[i]) & 255 for i in range(15))
    out, pos = [], rd.find(pat)
    while pos >= 0:
        p = pos; k = (raw[p] - 0x89) & 255
        f = None
        if p >= 4:
            ln = int.from_bytes(bytes((raw[p - 4 + i] - k) & 255 for i in range(4)), 'little')
            for fn, t in pngs.get(ln, []):
                if all(((raw[p + x] - t[x]) & 255) == k for x in range(29)):
                    f = fn; break
        out.append((p, f)); pos = rd.find(pat, pos + 1)
    return out


def dandy_name(gdir, dest):
    """Da o nome original (da tabela dos .bin) aos PNGs coletados em dest; reorganiza em dest/<bin>/."""
    bindir = os.path.join(gdir, 'Data', 'Bin')
    pngs = {}
    for f in os.listdir(dest):
        if f.endswith('.png'):
            b = open(os.path.join(dest, f), 'rb').read(); pngs.setdefault(len(b), []).append((f, b))
    named = {}
    for bn in ('dandy_sheets', 'dandy_dynamics', 'monster_sheets', 'monster_dynamics'):
        p = os.path.join(bindir, bn + '.bin')
        if not os.path.exists(p): continue
        raw = open(p, 'rb').read()
        rows, loc = table_rows(raw), locate(raw, pngs)
        starts = [r[1] for r in rows]; used = {}
        for p_, f_ in loc:
            if not f_ or not rows: continue
            lo, hi = 0, len(rows) - 1
            while lo < hi:
                mid = (lo + hi + 1) // 2
                if starts[mid] - 21 <= p_ - 4: lo = mid
                else: hi = mid - 1
            k = used.get(lo, 0); used[lo] = k + 1
            nm = rows[lo][0] if k == 0 else '%s_%d' % (rows[lo][0], k + 1)
            named[f_] = (bn, nm.replace('/', '_'))
    for f, (bn, nm) in named.items():
        d = os.path.join(dest, bn); os.makedirs(d, exist_ok=True)
        dst = os.path.join(d, nm + '.png'); i = 1
        while os.path.exists(dst): dst = os.path.join(d, '%s_x%d.png' % (nm, i)); i += 1
        shutil.move(os.path.join(dest, f), dst)
    return len(named)

def read_dandy(gdir, game_out):
    """Dandy Boy Adventures (Dandy.exe + Data/Bin/*.bin, formato proprio e ofuscado).
    As imagens ja decodificadas sao coletadas da memoria do jogo rodando no Wine
    (precisa de wine e gcc). Nomes vem da tabela dos .bin (o que nao casar fica com hash)."""
    import subprocess, tempfile, signal
    exe = os.path.join(gdir, 'Dandy.exe')
    if not (os.path.isfile(exe) and os.path.isdir(os.path.join(gdir, 'Data', 'Bin'))):
        return 0
    wine, gcc = shutil.which('wine'), shutil.which('gcc')
    if not wine or not gcc:
        print("  ! Dandy: precisa de wine e gcc no PATH"); return 0
    secs = int(os.environ.get('DANDY_SECONDS', '75'))
    dest = os.path.join(game_out, 'dandy')
    os.makedirs(dest, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        c, so = os.path.join(tmp, 'scan.c'), os.path.join(tmp, 'scan.so')
        with open(c, 'w') as fh: fh.write(DANDY_C)
        r = subprocess.run([gcc, '-shared', '-fPIC', '-O2', '-o', so, c, '-lpthread'])
        if r.returncode: print("  ! Dandy: falha ao compilar o coletor"); return 0
        env = dict(os.environ, LD_PRELOAD=so, DANDY_OUT=dest)
        print(f"  rodando Dandy.exe por {secs}s no wine (abre uma janela)...")
        p = subprocess.Popen([wine, 'Dandy.exe'], cwd=gdir, env=env, start_new_session=True,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try: p.wait(timeout=secs)
        except subprocess.TimeoutExpired: pass
        try: os.killpg(p.pid, signal.SIGTERM)
        except ProcessLookupError: pass
    total = len([f for f in os.listdir(dest) if f.endswith('.png')])
    try: dandy_name(gdir, dest)
    except Exception as e: print("  ! Dandy: nomes originais falharam (%s); ficam com hash" % e)
    return total

def build_all(game_out, all_out):
    n = 0
    for root, _, files in os.walk(game_out):
        for fn in files:
            rel = os.path.relpath(os.path.join(root, fn), game_out)
            flat = rel.replace(os.sep, '__')
            os.makedirs(all_out, exist_ok=True)
            shutil.copy2(os.path.join(root, fn), os.path.join(all_out, flat))
            n += 1
    return n

def main():
    if len(sys.argv) != 3:
        sys.exit("uso: extract_media.py <pasta_do_jogo> <pasta_de_saida>")
    src, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    gdir = os.path.join(src, 'game')
    if not os.path.isdir(gdir):
        gdir = src                                # ex.: jogos Godot (game.pck na raiz)
    if os.path.exists(out) and os.listdir(out):
        sys.exit(f"{out} ja existe e nao esta vazia; apague ou escolha outra")
    game_out, all_out = os.path.join(out, 'game'), os.path.join(out, 'all')
    os.makedirs(game_out, exist_ok=True)
    total = 0
    for root, _, files in os.walk(gdir):          # soltos no jogo
        for fn in files:
            if is_media(fn):
                p = os.path.join(root, fn)
                total += save(game_out, os.path.relpath(p, gdir), p)
    for root, _, files in os.walk(gdir):          # dentro dos .rpa
        for fn in sorted(files):
            if fn.lower().endswith('.rpa'):
                total += read_rpa(os.path.join(root, fn), game_out)
            elif fn.lower().endswith('.pck'):
                total += read_pck(os.path.join(root, fn), game_out)
    total += read_dandy(gdir, game_out)           # Dandy Boy Adventures (.bin)
    copied = build_all(game_out, all_out)
    print(f"{total} midias em {game_out}, {copied} em {all_out}")

main()
