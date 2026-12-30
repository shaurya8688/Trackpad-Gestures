# Draws the app icon with Blender (pip install bpy):  python icon.py c 1024 300 icon.png
import bpy,math,sys,json,mathutils
from math import *
S=100.0
def reset(w,h,ppu,spp,transparent=False,cx=540,cy=675):
    bpy.ops.wm.read_factory_settings(use_empty=True); sc=bpy.context.scene
    sc.render.engine='CYCLES'; c=sc.cycles; c.device='CPU'; c.samples=spp; c.use_adaptive_sampling=True; c.adaptive_threshold=.02; c.use_denoising=True; c.max_bounces=6; c.caustics_reflective=False; c.caustics_refractive=False
    sc.render.resolution_x=round(w*ppu); sc.render.resolution_y=round(h*ppu); sc.render.film_transparent=transparent
    sc.view_settings.view_transform='AgX'
    try: sc.view_settings.look='AgX - Medium High Contrast'
    except Exception as e: print(e)
    cam=bpy.data.cameras.new('c'); o=bpy.data.objects.new('c',cam); sc.collection.objects.link(o); sc.camera=o; H=34
    o.location=((cx-540)/S,-(cy-675)/S,H); cam.sensor_fit='HORIZONTAL'; cam.sensor_width=36; cam.lens=36*H/(w/S); cam.clip_end=200
    wd=bpy.data.worlds.new('w'); sc.world=wd; wd.use_nodes=True; wd.node_tree.nodes['Background'].inputs[0].default_value=(.55,.68,.78,1); wd.node_tree.nodes['Background'].inputs[1].default_value=.22
    return sc
def P(x,y): return ((x-540)/S,-(y-675)/S)
def mat(name,col,metal=0,rough=.5,emit=None,es=0,coat=0,noise=0,nscale=60,dish=0,spec=.5,stretch=None):
    m=bpy.data.materials.new(name); m.use_nodes=True; n=m.node_tree; b=n.nodes['Principled BSDF']; b.inputs['Base Color'].default_value=(*col,1); b.inputs['Metallic'].default_value=metal; b.inputs['Roughness'].default_value=rough; b.inputs['Specular IOR Level'].default_value=spec
    if coat: b.inputs['Coat Weight'].default_value=coat; b.inputs['Coat Roughness'].default_value=.08
    if emit: b.inputs['Emission Color'].default_value=(*emit,1); b.inputs['Emission Strength'].default_value=es
    L=n.links; last=None
    if noise:
        tc=n.nodes.new('ShaderNodeTexCoord'); mp=n.nodes.new('ShaderNodeMapping'); nz=n.nodes.new('ShaderNodeTexNoise'); bp=n.nodes.new('ShaderNodeBump'); nz.inputs['Scale'].default_value=nscale; nz.inputs['Detail'].default_value=4
        if stretch: mp.inputs['Scale'].default_value=stretch
        L.new(tc.outputs['Object'],mp.inputs[0]); L.new(mp.outputs[0],nz.inputs['Vector']); bp.inputs['Strength'].default_value=noise; bp.inputs['Distance'].default_value=.01; L.new(nz.outputs[0],bp.inputs['Height']); last=bp
        rr=n.nodes.new('ShaderNodeMapRange'); rr.inputs[3].default_value=max(.02,rough-.05); rr.inputs[4].default_value=rough+.07; L.new(nz.outputs[0],rr.inputs[0]); L.new(rr.outputs[0],b.inputs['Roughness'])
    if dish:
        tc=n.nodes.new('ShaderNodeTexCoord'); vl=n.nodes.new('ShaderNodeVectorMath'); vl.operation='DOT_PRODUCT'; L.new(tc.outputs['Object'],vl.inputs[0]); L.new(tc.outputs['Object'],vl.inputs[1]); bp=n.nodes.new('ShaderNodeBump'); bp.inputs['Strength'].default_value=1; bp.inputs['Distance'].default_value=dish; L.new(vl.outputs['Value'],bp.inputs['Height'])
        if last: L.new(last.outputs[0],bp.inputs['Normal'])
        last=bp
    if last: L.new(last.outputs[0],b.inputs['Normal'])
    return m
def rr(w,h,r,n=12):
    out=[]
    for cx,cy,a in((w/2-r,h/2-r,0),(-w/2+r,h/2-r,pi/2),(-w/2+r,-h/2+r,pi),(w/2-r,-h/2+r,1.5*pi)):
        out+=[(cx+r*cos(a+i/n*pi/2),cy+r*sin(a+i/n*pi/2)) for i in range(n+1)]
    return out
def slab(name,x,y,w,h,r,z0,z1,m,bev=.03,seg=4,hole=None):
    pts=rr(w,h,r,28 if r>1 else 12); me=bpy.data.meshes.new(name); n=len(pts); me.from_pydata([(a,b,z0) for a,b in pts]+[(a,b,z1) for a,b in pts],[],[list(range(n))[::-1],list(range(n,2*n))]+[[i,(i+1)%n,n+(i+1)%n,n+i] for i in range(n)]); o=bpy.data.objects.new(name,me); bpy.context.scene.collection.objects.link(o); o.location=(x,y,0); me.materials.append(m)
    if hole:
        for hh in hole: b=o.modifiers.new('b','BOOLEAN'); b.object=hh; b.operation='DIFFERENCE'; b.solver='EXACT'; hh.hide_render=True; hh.hide_viewport=True
    if bev: b=o.modifiers.new('v','BEVEL'); b.width=bev; b.segments=seg; b.limit_method='ANGLE'; b.angle_limit=.6; b.harden_normals=False
    me.polygons.foreach_set('use_smooth',[True]*len(me.polygons)); s=o.modifiers.new('w','WEIGHTED_NORMAL'); s.keep_sharp=True
    return o
def area(loc,to,sx,sy,e,col=(1,1,1),vis=True):
    l=bpy.data.lights.new('a','AREA'); l.shape='RECTANGLE'; l.size=sx; l.size_y=sy; l.energy=e; l.color=col; o=bpy.data.objects.new('a',l); bpy.context.scene.collection.objects.link(o); o.location=loc; o.rotation_euler=(mathutils.Vector(to)-mathutils.Vector(loc)).to_track_quat('-Z','Y').to_euler(); o.visible_camera=False; o.visible_glossy=vis; return o
def lights(k=1):
    area((-9,8,9),(0,0,0),5,5,1500*k,(1,.93,.84)); area((10,-4,12),(0,0,0),9,9,300*k,(.62,.82,1))
    # overhead window panes: what the metal and glass reflect
    for i,(x,w) in enumerate(((-9,5),(-1.5,2.2))): area((x,5,30),(x*.6,0,0),w,26,900*k*(1 if i==0 else .55),(1,.97,.92))
def save(p,fmt='JPEG'):
    r=bpy.context.scene.render; r.image_settings.file_format=fmt; r.image_settings.color_mode='RGBA' if fmt=='PNG' else 'RGB'; r.image_settings.quality=93; r.filepath=p; bpy.ops.render.render(write_still=True)
CORAL=(1,.2,.075); TEAL=(.16,.47,.42)
def body(): return mat('body',(.030,.092,.128),1,.36,noise=.25,nscale=230)

import mathutils
which,px,spp,out=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]),sys.argv[4]
sc=reset(1024,1024,px/1024,spp,True,540,675); sc.camera.location=(0,0,34)
sc.view_settings.view_transform='Standard'; sc.view_settings.look='None'; sc.view_settings.exposure=-.35
def tube(pts,r,m,caps=True):
    cu=bpy.data.curves.new('t','CURVE'); cu.dimensions='3D'; cu.bevel_depth=r; cu.bevel_resolution=16; cu.use_fill_caps=True
    s=cu.splines.new('POLY'); s.points.add(len(pts)-1)
    for p,q in zip(s.points,pts): p.co=(*q,1)
    s.use_smooth=True; o=bpy.data.objects.new('t',cu); sc.collection.objects.link(o); cu.materials.append(m)
    if caps:
        for q in(pts[0],pts[-1]): ball(q,r*.999,m)
    return o
def ball(p,r,m):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=96,ring_count=64,radius=r,location=p); o=bpy.context.object; o.data.materials.append(m); o.data.polygons.foreach_set('use_smooth',[True]*len(o.data.polygons)); return o
def arc(R,a0,a1,z,n=160,cx=0,cy=0): return [(cx+R*cos(a0+(a1-a0)*i/n),cy+R*sin(a0+(a1-a0)*i/n),z) for i in range(n+1)]
coral=mat('coral',(1,.17,.045),0,.2,coat=1); white=mat('white',(.93,.95,.95),0,.2,coat=1)
teal=mat('teal',(.010,.215,.26),.25,.3,coat=.7); deep=mat('deep',(.004,.035,.047),.2,.4,coat=.3); silver=mat('silver',(.74,.79,.80),.55,.34,coat=.3)
W=8.24;R=1.86
if which=='a':      # ring on a glossy teal tile
    slab('t',0,0,W,W,R,-1,0,teal,.2,12)
    tube(arc(2.25,radians(50),radians(362),.62),.52,coral); ball((2.25*cos(radians(50)),2.25*sin(radians(50)),.95),.95,white)
if which=='b':      # the tile is the trackpad
    slab('t',0,0,W,W,R,-1,0,teal,.16,10); slab('r',0,0,7.0,7.0,1.36,-.5,.015,deep,0); slab('p',0,0,6.8,6.8,1.28,-.5,.10,silver,.07,8)
    tube(arc(2.1,radians(50),radians(362),.5),.46,coral); ball((2.1*cos(radians(50)),2.1*sin(radians(50)),.85),.86,coral)
if which=='c':      # a trackpad floating at an angle over the tile
    slab('t',0,0,W,W,R,-1,0,teal,.16,10)
    e=bpy.data.objects.new('e',None); sc.collection.objects.link(e)
    base=slab('b',0,0,6.1,4.4,.75,-.02,.42,deep,.08,8); top=slab('p',0,0,5.8,4.1,.62,.3,.50,silver,.05,6)
    ob=[base,top]; n0=set(sc.collection.objects); tube(arc(1.25,radians(48),radians(362),.80),.32,coral); ball((1.25*cos(radians(48)),1.25*sin(radians(48)),1.05),.6,coral)
    ob+=[o for o in sc.collection.objects if o not in n0]
    for o in ob: o.parent=e
    e.location=(0,.1,3.1); e.rotation_euler=(radians(-46),radians(0),radians(0)); e.rotation_euler=(mathutils.Euler((radians(-38),0,0)).to_matrix()@mathutils.Euler((0,0,radians(32))).to_matrix()).to_euler(); e.scale=(1.0,)*3
area((-7,9,11),(0,0,0),5,5,1500,(1,.96,.9)); area((9,-6,10),(0,0,0),8,8,420,(.55,.85,1)); area((-3,7,22),(-1.5,2,0),16,5,900,(1,1,1)); area((0,-11,6),(0,0,.5),9,2,260,(.6,.95,1))
save(out,'PNG')
