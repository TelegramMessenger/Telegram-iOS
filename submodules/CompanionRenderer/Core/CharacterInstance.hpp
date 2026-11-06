#pragma once
#include "GiftModel.hpp"
#include <deque>
#include <map>

namespace gift {
// Decoded resources are shared and immutable. Only instances own a live pose.
struct AssetResource {
    std::shared_ptr<const GiftModel> data;
    std::string key,path;
    size_t fileBytes=0;
};
template<AssetKind Kind> struct ComponentAsset : AssetResource {};
using ModelAsset=ComponentAsset<AssetKind::Model>;
using AnimationClip=ComponentAsset<AssetKind::Animation>;
using MaterialSet=ComponentAsset<AssetKind::Materials>;
using ItemAsset=ComponentAsset<AssetKind::Item>;
using SceneAsset=ComponentAsset<AssetKind::Scene>;

class AssetLibrary {
public:
    std::shared_ptr<const ModelAsset> model(const std::string&,bool subdivide=true);
    std::shared_ptr<const ItemAsset> item(const std::string&,bool subdivide=true);
    std::shared_ptr<const AnimationClip> animation(const std::string&);
    std::shared_ptr<const MaterialSet> materials(const std::string&);
    std::shared_ptr<const SceneAsset> scene(const std::string&);
private:
    // Exact byte comparison resolves hash collisions; no path/mtime assumptions.
    struct Entry {std::string bytes,key;bool subdivide;std::weak_ptr<const GiftModel> data;};
    std::vector<Entry> entries;
    std::deque<AssetResource> recent;
    AssetResource load(const std::string&,AssetKind,bool);
};
struct LocalPose {
    Vec3 translation,scale{1,1,1};Vec4 rotation{0,0,0,1};
    std::array<float,16> weights{};
};
struct BoundTrack {
    const GiftModel::Channel* channel=nullptr;int node=-1;
    std::array<int,16> morphs{};
};
struct RigInstance {
    AssetResource resource;
    std::shared_ptr<const AnimationClip> clip;
    std::vector<BoundTrack> tracks;
    std::vector<LocalPose> local,transitionFrom;
    Pose pose;
    std::vector<int> externalNodes;
    float time=0,fadeElapsed=0,fadeDuration=0;
    // A clip played once returns to `returnClip`; without one it holds its last pose and reports `finished`.
    bool once=false,finished=false;
    std::shared_ptr<const AnimationClip> returnClip;
    float returnFade=0;
    void initialize(const AssetResource&);
    void selectClip(std::shared_ptr<const AnimationClip>,float fadeSeconds);
    void playOnce(std::shared_ptr<const AnimationClip>,float fadeSeconds,std::shared_ptr<const AnimationClip> then,float returnSeconds);
    void advance(float seconds);
    void sample();
    void resolve(const Mat4& root={},const Pose* character=nullptr);
    float duration()const;
};
struct ItemInstance {
    std::string socket;
    std::shared_ptr<const ItemAsset> asset;
    std::shared_ptr<const MaterialSet> materials;
    RigInstance rig;
    int socketNode=-1;Mat4 socketOffset;
};
struct MaterialBinding {const AssetResource* resource;size_t index;};
// A morph driven on top of the clip. It eases toward `target`; a pulse rises and falls once (a blink).
// While a node shows an expression, its other clip morphs are scaled down by it, so faces do not mix.
struct Expression {
    int node=-1,morph=-1;
    float current=0,target=0,speed=8;
    float pulseElapsed=-1,pulseDuration=0,pulsePeak=0;
    float value()const;
};
// Procedural motion layered over the clip, in the character's space (+Y up, the camera on +Z).
struct Liveliness {
    float yaw=0,pitch=0,targetYaw=0,targetPitch=0,look=0,targetLook=0; // head turn, radians; weight 0...1
    float idle=0,targetIdle=0,phase=0; // breathing and sway, 0...1
};
class CharacterInstance {
public:
    std::shared_ptr<const ModelAsset> model;
    std::shared_ptr<const MaterialSet> materials;
    std::shared_ptr<const SceneAsset> environment;
    RigInstance body;
    std::vector<ItemInstance> items;
    std::vector<Expression> expressions;
    Liveliness liveliness;
    Camera camera;RenderProfile profile;Bounds bounds;

    // Renderer stages a copy, prepares GPU resources, then commits it atomically.
    std::vector<std::string> setModel(std::shared_ptr<const ModelAsset>);
    void applyMaterials(std::shared_ptr<const MaterialSet>);
    void attach(const std::string& socket,std::shared_ptr<const ItemAsset>);
    void detach(const std::string& socket);
    void applyItemMaterials(const std::string&,std::shared_ptr<const MaterialSet>);
    void play(std::shared_ptr<const AnimationClip>,bool playing,float fadeSeconds=.2f);
    void playItem(const std::string&,std::shared_ptr<const AnimationClip>,bool playing,float fadeSeconds=.2f);
    // Plays `clip` once over the current loop, then cross-fades back to that loop.
    void playOnce(std::shared_ptr<const AnimationClip> clip,float fadeSeconds,float returnSeconds);
    void playItemOnce(const std::string& socket,std::shared_ptr<const AnimationClip>);
    void setExpression(const std::string& node,const std::string& morph,float weight,float speed);
    void pulseExpression(const std::string& node,const std::string& morph,float peak,float seconds);
    void clearExpressions();
    // Takes over another instance's face (by node and morph id), head turn and breathing: a look change keeps what
    // the duck is doing. Expressions this model cannot show are dropped.
    void adoptLiveState(const CharacterInstance& from);
    int nodeIndex(const std::string& id)const;
    void setEnvironment(std::shared_ptr<const SceneAsset>);
    void advance(float seconds);
    void seek(float seconds);
    void evaluate();
    MaterialBinding binding(const RigInstance&,const Primitive&,const MaterialSet*)const;
    size_t fileBytes()const;
    size_t triangleCount()const;
    size_t sourceVertexCount()const;
private:
    void applyExpressions();
    bool applyLiveliness();
    void carryWingsWithBody();
    void rotateInCharacterSpace(int node,Vec3 axis,float angle);
    void bindItem(ItemInstance&)const;
    void checkMaterials(const GiftModel&,const MaterialSet&)const;
};
}
