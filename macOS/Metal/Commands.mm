#include "Backend.h"

// The renderer already uses a typed function table for its graphics commands.
// Populate the subset used by X-Ray directly, without a GL library, context,
// driver shader compilation or window. The GL enums are the engine-side ABI.
namespace xrmetal
{
namespace
{
void text(const std::string& string, GLsizei capacity, GLsizei* length, GLchar* data)
{
    auto n = std::min(string.size(), size_t(std::max(0, capacity-1)));
    if (data && capacity > 0)
    {
        std::memcpy(data, string.data(), n);
        data[n] = 0;
    }
    if (length) *length = GLsizei(n);
}

void parameter(GLuint index, GLenum name, GLint value)
{
    auto& s = hw->samplers[index];
    auto& k = s.key;
    switch (name)
    {
    case GL_TEXTURE_MIN_FILTER: k.min=value; break;
    case GL_TEXTURE_MAG_FILTER: k.mag=value; break;
    case GL_TEXTURE_WRAP_S: k.s=value; break;
    case GL_TEXTURE_WRAP_T: k.t=value; break;
    case GL_TEXTURE_WRAP_R: k.r=value; break;
    case GL_TEXTURE_COMPARE_MODE: k.mode=value; break;
    case GL_TEXTURE_COMPARE_FUNC: k.func=value; break;
    case GL_TEXTURE_MAX_ANISOTROPY: k.anisotropy=value; break;
    case GL_TEXTURE_MAX_LEVEL: return; // full chain allocated with the resource
    default: fail("Unexpected sampler state");
    }
    s.state = nil;
}
GLuint renderbuffer;
struct Fence { uint64_t serial; };

void materialCommands()
{
    glCreateShader = [](GLenum type) {
        GLuint id = hw->shaders.add();
        hw->shaders[id].vertex = type == GL_VERTEX_SHADER;
        return id;
    };
    glShaderSource = [](GLuint id, GLsizei count, const char* const* strings, const GLint* lengths) {
        auto& src = hw->shaders[id].source;
        src.clear();
        for (int i=0;i<count;++i)
            src.append(strings[i], lengths && lengths[i]>=0 ? size_t(lengths[i]) : std::strlen(strings[i]));
    };
    glCompileShader = [](GLuint shader) { hw->compile(hw->shaders[shader]); };
    glGetShaderiv = [](GLuint id, GLenum name, GLint* value) {
        auto& shader = hw->shaders[id];
        if (name == GL_COMPILE_STATUS) *value = shader.fn != nullptr;
        else if (name == GL_INFO_LOG_LENGTH) *value = int(shader.error.size()+1);
        else if (name == GL_SHADER_SOURCE_LENGTH) *value = int(shader.source.size()+1);
        else *value = 0;
    };
    glGetShaderInfoLog = [](GLuint shader, GLsizei n, GLsizei* size, GLchar* buf) {
        text(hw->shaders[shader].error,n,size,buf);
    };
    glGetShaderSource = [](GLuint shader, GLsizei n, GLsizei* size, GLchar* buf) {
        text(hw->shaders[shader].source,n,size,buf);
    };
    glCreateProgram = [] { return hw->programs.add(); };
    glDeleteShader = [](GLuint shader) { hw->shaders.erase(shader); };
    glDeleteProgram = [](GLuint program) { hw->programs.erase(program); };
    glAttachShader = [](GLuint program, GLuint shader) { hw->programs[program].attach(hw->shaders[shader]); };
    // Each separable stage is a self-contained MTLFunction. Attachment
    // retains it, and the pipeline is finalized once the draw formats are known.
    glDetachShader = [](GLuint, GLuint) {};
    glProgramParameteri = [](GLuint, GLenum, GLint) {};
    glLinkProgram = [](GLuint) {};
    glValidateProgramPipeline = [](GLuint) {};
    glBindFragDataLocation = [](GLuint, GLuint, const char*) {}; // mapped by translate()
    glGetProgramiv = [](GLuint id, GLenum name, GLint* value) {
        const auto& fn = hw->programs[id].fn;
        if (name == GL_LINK_STATUS) *value = fn != nullptr;
        else if (name == GL_ACTIVE_UNIFORMS) *value = int(fn->meta.uniforms.size());
        else if (name == GL_ACTIVE_UNIFORM_MAX_LENGTH)
        {
            *value = 1;
            for (auto& u : fn->meta.uniforms)
                *value = std::max(*value,int(u.name.size()+4));
        }
        else *value = 0;
    };
    glGetActiveUniform = [](GLuint program, GLuint index, GLsizei capacity, GLsizei* length,
                            GLint* size, GLenum* type, GLchar* name) {
        const auto& u = hw->programs[program].fn->meta.uniforms.at(index);
        *size = u.count;
        *type = u.type;
        text(u.stride ? u.name+"[0]" : u.name, capacity,length,name);
    };
    glGetUniformLocation = [](GLuint program, const char* name) {return hw->programs[program].location(name);};
    glGenProgramPipelines = [](GLsizei n, GLuint* p){ hw->stages.generate(n,p); };
    glDeleteProgramPipelines = [](GLsizei n, const GLuint* p){ hw->stages.erase(n,p); };
    glUseProgramStages = [](GLuint pipe, GLbitfield mask, GLuint program) {
        if (mask & GL_VERTEX_SHADER_BIT) hw->stages[pipe].vs = program;
        if (mask & GL_FRAGMENT_SHADER_BIT) hw->stages[pipe].ps = program;
        if (program && (mask & GL_GEOMETRY_SHADER_BIT)) fail("Geometry shaders are not supported");
    };
    glBindProgramPipeline = [](GLuint pipeline) { hw->pipeline = pipeline; };
    glProgramUniform1i = [](GLuint p, GLint loc, GLint value) {
        float bits;
        std::memcpy(&bits,&value,sizeof value);
        hw->programs[p].set(loc,1,1,1,false,&bits);
    };
    glProgramUniform1f = [](GLuint p, GLint loc, float x) { hw->programs[p].set(loc,1,1,1,false,&x); };
    glProgramUniform2f = [](GLuint p, GLint loc, float x, float y) {
        const float v[]{x,y};
        hw->programs[p].set(loc,1,2,1,false,v);
    };
    glProgramUniform3f = [](GLuint p, GLint loc, float x, float y, float z) {
        const float v[]{x,y,z};
        hw->programs[p].set(loc,1,3,1,false,v);
    };
    glProgramUniform4f = [](GLuint p, GLint loc, float x, float y, float z, float w) {
        const float v[]{x,y,z,w};
        hw->programs[p].set(loc,1,4,1,false,v);
    };
    glProgramUniform2fv = [](GLuint p, GLint loc, GLsizei n, const float* v) {hw->programs[p].set(loc,n,2,1,false,v);};
    glProgramUniform3fv = [](GLuint p, GLint loc, GLsizei n, const float* v) {hw->programs[p].set(loc,n,3,1,false,v);};
    glProgramUniform4fv = [](GLuint p, GLint loc, GLsizei n, const float* v) {hw->programs[p].set(loc,n,4,1,false,v);};
    glProgramUniformMatrix4fv = [](GLuint p, GLint loc, GLsizei n, GLboolean t, const float* v) {
        hw->programs[p].set(loc,n,4,4,t,v);
    };
    glProgramUniformMatrix4x3fv = [](GLuint p, GLint loc, GLsizei n, GLboolean t, const float* v) {
        hw->programs[p].set(loc,n,3,4,t,v);
    };
    glProgramUniformMatrix4x2fv = [](GLuint p, GLint loc, GLsizei n, GLboolean t, const float* v) {
        hw->programs[p].set(loc,n,2,4,t,v);
    };
}

void geometryCommands()
{
    glGenBuffers = [](GLsizei n, GLuint* p) {hw->buffers.generate(n,p);};
    glDeleteBuffers = [](GLsizei n, const GLuint* p) {hw->buffers.erase(n,p);};
    glBindBuffer = [](GLenum target, GLuint id) {hw->boundBuffer(target)=id;};
    glBufferData = [](GLenum target, GLsizeiptr size, const void* bytes, GLenum) {hw->data(target,size,bytes);};
    glGetBufferParameteriv = [](GLenum target, GLenum, GLint* size) {*size=int(hw->buffers[hw->boundBuffer(target)].length);};
    glMapBufferRange = [](GLenum target, GLintptr start, GLsizeiptr n, GLbitfield access) {
        return hw->map(target,start,n,access);
    };
    glMapBuffer = [](GLenum target, GLenum access) {
        auto& b = hw->buffers[hw->boundBuffer(target)];
        if (access != GL_READ_ONLY) b.patches.clear();
        return b.storage.contents;
    };
    glUnmapBuffer = [](GLenum) -> GLboolean {return GL_TRUE;};
    glGenVertexArrays = [](GLsizei n, GLuint* p) {hw->meshes.generate(n,p);};
    glDeleteVertexArrays = [](GLsizei n, const GLuint* p) {hw->meshes.erase(n,p);};
    glBindVertexArray = [](GLuint array) {hw->vao=array;};
    glEnableVertexAttribArray = [](GLuint) {}; // active fields are described by the shader and layout
    glVertexAttribPointer = [](GLuint index, GLint n, GLenum type, GLboolean norm, GLsizei stride, const void* data) {
        auto& mesh = hw->meshes[hw->vao];
        mesh.vertices = hw->vertexBuffer;
        mesh.layout.stride = stride;
        mesh.layout.attributes.at(index) = {uint32_t(attribute(type,n,norm)),uint32_t(uintptr_t(data))};
    };
    glDrawArrays = [](GLenum mode, GLint start, GLsizei n) {hw->draw(mode,n,start,0,1,false);};
    glDrawElements = [](GLenum mode, GLsizei n, GLenum, const void* ptr) {hw->draw(mode,n,uintptr_t(ptr),0,1,true);};
    glDrawElementsBaseVertex = [](GLenum mode, GLsizei n, GLenum, const void* ptr, GLint base) {
        hw->draw(mode,n,uintptr_t(ptr),base,1,true);
    };
    glDrawElementsInstancedBaseVertex = [](GLenum mode, GLsizei n, GLenum, const void* ptr, GLsizei instances, GLint base) {
        hw->draw(mode,n,uintptr_t(ptr),base,instances,true);
    };
    glMultiDrawElementsBaseVertex = [](GLenum mode, const GLsizei* count, GLenum type, const void* const* ptr,
        GLsizei n, const GLint* base) {
        if (n <= 0) return;
        // All static draws in this call share the shader and vertex layout.
        // Tessellated geometry uses a distinct vertex offset for every patch.
        bool sharedState = n > 1 && mode == GL_TRIANGLES && type == GL_UNSIGNED_SHORT;
        if (sharedState)
        {
            const auto pair = hw->stages[hw->pipeline];
            const auto& vs = hw->programs[pair.vs];
            sharedState = vs.fn && !(vs.fn->patch && hw->usePatches(vs, hw->programs[pair.ps]));
        }
        for (int i = 0; sharedState && i < n; ++i)
            sharedState = count[i] > 0 && count[i] % 3 == 0 && base[i] >= 0 && uintptr_t(ptr[i]) % 2 == 0;
        if (sharedState)
        {
            const DrawList list{count, ptr, base, static_cast<unsigned>(n)};
            hw->draw(mode, count[0], uintptr_t(ptr[0]), base[0], 1, true, nullptr, 0, &list);
        }
        else
            for (int i = 0; i < n; ++i)
                hw->draw(mode, count[i], uintptr_t(ptr[i]), base[i], 1, true);
    };
}

void imageCommands()
{
    glGenTextures = [](GLsizei n,GLuint* p){hw->textures.generate(n,p);};
    glDeleteTextures = [](GLsizei n,const GLuint* p){hw->textures.erase(n,p);};
    glActiveTexture = [](GLenum unit){hw->activeUnit=unit-GL_TEXTURE0;};
    glBindTexture = [](GLenum target,GLuint texture){hw->boundTexture(target)=texture;};
    glTexParameteriv = [](GLenum target, GLenum param, const GLint* data) {
        if (param==GL_TEXTURE_SWIZZLE_RGBA)
            std::copy_n(data,4,hw->texture(target).channels.begin());
    };
    glTexParameteri = [](GLenum, GLenum param, GLint value) {
        // DDS uploads set the full, pre-clamped mip range before allocation.
        if (param != GL_TEXTURE_MAX_LEVEL && !(param == GL_TEXTURE_BASE_LEVEL && !value))
            fail("Unexpected image parameter");
    };
    glTexStorage2D = [](GLenum type, GLsizei levels, GLenum format, GLsizei w, GLsizei h) {
        hw->allocateTexture(type,levels,format,w,h,1);
    };
    glTexStorage3D = [](GLenum type, GLsizei levels, GLenum format, GLsizei w, GLsizei h, GLsizei d) {
        hw->allocateTexture(type,levels,format,w,h,d);
    };
    glTexImage2D = [](GLenum target, GLint level, GLint internal, GLsizei w, GLsizei h,
        GLint border, GLenum format, GLenum type, const void* data) {
        if (level || border) fail("Unsupported video texture");
        hw->allocateTexture(target,1,internal,w,h,1);
        if (data) hw->uploadTexture(target,0,0,0,0,w,h,1,format,type,data);
    };
    glTexImage2DMultisample = [](GLenum target, GLsizei samples, GLenum fmt, GLsizei w, GLsizei h, GLboolean) {
        hw->allocateTexture(target,1,fmt,w,h,1,samples);
    };
    glTexSubImage2D = [](GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h,
        GLenum format, GLenum type, const void* data) {
        hw->uploadTexture(target,level,x,y,0,w,h,1,format,type,data);
    };
    glTexSubImage3D = [](GLenum target, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d,
        GLenum format, GLenum type, const void* data) {
        hw->uploadTexture(target,level,x,y,z,w,h,d,format,type,data);
    };
    glCompressedTexSubImage2D = [](GLenum target, GLint level, GLint x, GLint y, GLsizei w, GLsizei h,
        GLenum format, GLsizei n, const void* data) {
        hw->uploadTexture(target,level,x,y,0,w,h,1,format,0,data,n);
    };
    glCompressedTexSubImage3D = [](GLenum target, GLint level, GLint x, GLint y, GLint z, GLsizei w, GLsizei h, GLsizei d,
        GLenum format, GLsizei n, const void* data) {
        hw->uploadTexture(target,level,x,y,z,w,h,d,format,0,data,n);
    };
    glGenerateMipmap = [](GLenum target) {
        auto image=hw->texture(target).image;
        if (image.mipmapLevelCount<2) return;
        hw->end();
        hw->begin();
        auto enc=[hw->cmd blitCommandEncoder];
        [enc generateMipmapsForTexture:image];
        [enc endEncoding];
    };
    glGetTexLevelParameteriv = [](GLenum target, GLint level, GLenum param, GLint* result) {
        auto& tex=hw->texture(target);
        *result = std::max(1,int(param==GL_TEXTURE_WIDTH ? tex.image.width : tex.image.height)>>level);
    };
    glGenSamplers = [](GLsizei n,GLuint* p){hw->samplers.generate(n,p);};
    glDeleteSamplers = [](GLsizei n,const GLuint* p){hw->samplers.erase(n,p);};
    glBindSampler = [](GLuint unit,GLuint id){hw->units.at(unit).sampler=id;};
    glGetSamplerParameteriv = [](GLuint id,GLenum,GLint* p){*p=hw->samplers[id].key.min;};
    glSamplerParameteri = parameter;
    glSamplerParameterIuiv = [](GLuint id, GLenum, const GLuint* color){
        auto& s=hw->samplers[id];
        s.key.border=color[0] ? 2 : color[3] ? 1 : 0;
        s.state=nil;
    };
    glSamplerParameterf = [](GLuint,GLenum param,float value) {
        // Current presets use the complete mip range, with a zero default bias.
        if (param!=GL_TEXTURE_MIN_LOD && param!=GL_TEXTURE_MAX_LOD && param!=GL_TEXTURE_LOD_BIAS)
            fail("Unexpected sampler parameter");
    };
}

void targetCommands()
{
    glGenFramebuffers = [](GLsizei n,GLuint* p){hw->frames.generate(n,p);};
    glDeleteFramebuffers = [](GLsizei n,const GLuint* p){hw->end();hw->frames.erase(n,p);};
    glBindFramebuffer = [](GLenum target, GLuint id) {
        if (target!=GL_READ_FRAMEBUFFER) hw->drawFB=id;
        if (target!=GL_DRAW_FRAMEBUFFER) hw->readFB=id;
    };
    glFramebufferTexture2D = [](GLenum target,GLenum point,GLenum,GLuint texture,GLint){hw->attach(target,point,texture);};
    glDrawBuffers = [](GLsizei n,const GLenum* p) {
        auto& mask=hw->frames[hw->drawFB].mask;
        mask=0;
        for (int i=0;i<n;++i)
            if (p[i] != GL_NONE) mask|=1u<<(p[i]-GL_COLOR_ATTACHMENT0);
    };
    glDrawBuffer = [](GLenum p){glDrawBuffers(1,&p);};
    glReadBuffer = [](GLenum p){hw->frames[hw->readFB].read=p;};
    glGenRenderbuffers = [](GLsizei n,GLuint* p){hw->textures.generate(n,p);};
    glDeleteRenderbuffers = [](GLsizei n,const GLuint* p){hw->textures.erase(n,p);};
    glBindRenderbuffer = [](GLenum,GLuint id){renderbuffer=id;};
    glRenderbufferStorage = [](GLenum,GLenum format,GLsizei w,GLsizei h) {
        auto& bound=hw->boundTexture(GL_TEXTURE_2D);
        const GLuint saved=bound;
        bound=renderbuffer;
        hw->textures[bound].target=true;
        hw->allocateTexture(GL_TEXTURE_2D,1,format,w,h,1);
        bound=saved;
    };
    glFramebufferRenderbuffer = [](GLenum target,GLenum point,GLenum,GLuint id){hw->attach(target,point,id);};
    glCheckFramebufferStatus = [](GLenum target) -> GLenum {
        auto& f=hw->frames[target==GL_READ_FRAMEBUFFER?hw->readFB:hw->drawFB];
        if (!f.depth && std::none_of(f.colors.begin(), f.colors.end(), [](GLuint v){return v!=0;}))
            return GL_FRAMEBUFFER_INCOMPLETE_MISSING_ATTACHMENT;
        return GL_FRAMEBUFFER_COMPLETE;
    };
    glViewport = [](GLint x,GLint y,GLsizei w,GLsizei h){
        auto& v=hw->viewport;
        v.originX=x;v.originY=y;v.width=w;v.height=h;
    };
    glDepthRangef = [](GLfloat lo,GLfloat hi){hw->viewport.znear=lo;hw->viewport.zfar=hi;};
    glScissor = [](GLint x,GLint y,GLsizei w,GLsizei h){hw->scissor={x,y,w,h};};
    glClear = [](GLbitfield mask){hw->clear(mask);};
    glClearColor = [](float r,float g,float b,float a){hw->clearColor=MTLClearColorMake(r,g,b,a);};
    glClearStencil = [](GLint ref){hw->clearStencil=ref;};
    glClearDepthf = [](GLfloat z){hw->clearDepth=z;};
    glClearBufferfv = [](GLenum target, GLint index, const GLfloat* color){
        auto old=hw->clearColor;
        glClearColor(color[0],color[1],color[2],color[3]);
        hw->clear(GL_COLOR_BUFFER_BIT);
        hw->clearColor=old;
    };
    glBlitFramebuffer = [](GLint sx,GLint sy,GLint ex,GLint ey,GLint x,GLint y,GLint right,GLint bottom,
        GLbitfield mask,GLenum filter) {
        if (mask!=GL_COLOR_BUFFER_BIT) fail("Unsupported framebuffer copy");
        hw->blit(sx,sy,ex,ey,x,y,right,bottom,filter);
    };
    glReadPixels = [](GLint x,GLint y,GLsizei w,GLsizei h,GLenum format,GLenum type,void* bytes) {
        hw->read(x,y,w,h,format,type,bytes);
    };
    glPixelStorei = [](GLenum p,GLint v){if(p==GL_PACK_ALIGNMENT)hw->packAlignment=v;};
}

void stateCommands()
{
    glEnable = [](GLenum f){hw->enable(f,true);};
    glDisable = [](GLenum f){hw->enable(f,false);};
    glStencilFunc = [](GLenum func,GLint ref,GLuint mask){
        hw->depth.compare=func;
        hw->stencilRef=ref;
        hw->depth.readMask=mask&255;
    };
    glStencilMask = [](GLuint mask){hw->depth.writeMask=mask&255;};
    glStencilOp = [](GLenum f,GLenum z,GLenum pass){
        hw->depth.fail=f;
        hw->depth.zfail=z;
        hw->depth.pass=pass;
    };
    glDepthMask = [](GLboolean value){hw->depth.write=value;};
    glDepthFunc = [](GLenum value){hw->depth.function=value;};
    glCullFace = [](GLenum face){hw->cull=face;};
    glPolygonMode = [](GLenum,GLenum mode){hw->wire=mode==GL_LINE;};
    glBlendFuncSeparate = [](GLenum sf,GLenum df,GLenum sa,GLenum da){
        auto& b=hw->blend;
        b.rgbSrc=sf;b.rgbDest=df;b.alphaSrc=sa;b.alphaDest=da;
    };
    glBlendEquationSeparate = [](GLenum rgb,GLenum alpha){hw->blend.rgbOp=rgb;hw->blend.alphaOp=alpha;};
    glColorMask = [](GLboolean r, GLboolean g, GLboolean b, GLboolean a){
        hw->blend.writeMask=(r?MTLColorWriteMaskRed:0)|(g?MTLColorWriteMaskGreen:0)|
            (b?MTLColorWriteMaskBlue:0)|(a?MTLColorWriteMaskAlpha:0);
    };
}

void syncCommands()
{
    glFenceSync = [](GLenum,GLbitfield){
        return reinterpret_cast<GLsync>(new Fence{hw->cmd?hw->serial:hw->serial-1});
    };
    glClientWaitSync = [](GLsync f,GLbitfield flags,GLuint64 timeout) -> GLenum {
        auto serial=reinterpret_cast<Fence*>(f)->serial;
        if ((flags&GL_SYNC_FLUSH_COMMANDS_BIT) && serial==hw->serial) hw->submit(false);
        if (serial<=hw->complete->last.load(std::memory_order_acquire))return GL_ALREADY_SIGNALED;
        return timeout && hw->complete->wait(serial, timeout) ? GL_CONDITION_SATISFIED : GL_TIMEOUT_EXPIRED;
    };
    glDeleteSync = [](GLsync f){delete reinterpret_cast<Fence*>(f);};
    glFlush = []{hw->submit(false);};
    glGenQueries = [](GLsizei n,GLuint* p){hw->queries.generate(n,p);};
    glDeleteQueries = [](GLsizei n,const GLuint* p){hw->queries.erase(n,p);};
    glBeginQuery = [](GLenum,GLuint index){hw->beginQuery(index);};
    glEndQuery = [](GLenum){hw->endQuery();};
    glGetQueryObjectiv = [](GLuint id,GLenum key,GLint* p){*p=GLint(hw->query(id,key));};
    glGetQueryObjecti64v = [](GLuint id,GLenum key,GLint64* p){*p=GLint64(hw->query(id,key));};
    glGetQueryObjectuiv = [](GLuint id,GLenum key,GLuint* p){*p=GLuint(hw->query(id,key));};
}
} // namespace

void markTarget(unsigned id) {hw->textures[id].target=true;}

void installCommands()
{
    GLAD_GL_ARB_separate_shader_objects=1;
    GLAD_GL_ARB_get_program_binary=0;
    GLAD_GL_ARB_vertex_attrib_binding=0;
    GLAD_GL_ARB_texture_float=1;
    GLAD_GL_EXT_texture_filter_anisotropic=1;
    glGetIntegerv=[](GLenum request,GLint* v){
        switch(request)
        {
        case GL_MAX_TEXTURE_SIZE: *v=16384;break;
        case GL_MAX_VERTEX_TEXTURE_IMAGE_UNITS: *v=16;break;
        case GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS: *v=maxImages;break;
        case GL_MAX_VERTEX_UNIFORM_COMPONENTS: *v=16384;break;
        case GL_PACK_ALIGNMENT: *v=hw->packAlignment;break;
        case GL_DRAW_FRAMEBUFFER_BINDING: *v=hw->drawFB;break;
        case GL_READ_FRAMEBUFFER_BINDING: *v=hw->readFB;break;
        case GL_READ_BUFFER: *v=hw->frames[hw->readFB].read;break;
        case GL_TEXTURE_BINDING_2D: *v=hw->boundTexture(GL_TEXTURE_2D);break;
        case GL_MAX_FRAMEBUFFER_WIDTH: case GL_MAX_FRAMEBUFFER_HEIGHT: *v=16384;break;
        default: fail("Unexpected device query");
        }
    };
    glGetString=[](GLenum request) {
        const char* info=request==GL_RENDERER?hw->name.c_str():request==GL_VENDOR?"Apple":
            request==GL_SHADING_LANGUAGE_VERSION?"Metal Shading Language":"Metal";
        return reinterpret_cast<const GLubyte*>(info);
    };
    glGetError=[]()->GLenum{return hw->complete->error.load(std::memory_order_relaxed)?GL_INVALID_OPERATION:GL_NO_ERROR;};
    materialCommands();
    geometryCommands();
    imageCommands();
    targetCommands();
    stateCommands();
    syncCommands();
}
} // namespace xrmetal
