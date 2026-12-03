#ifndef LIVING_SETTLEMENT_MUJOCO_SOFT_CONTACT_H
#define LIVING_SETTLEMENT_MUJOCO_SOFT_CONTACT_H

#include <mujoco/mujoco.h>

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

#include <string>
#include <vector>

namespace living_settlement {

struct ActuatorControlBinding {
    std::string input_source;  // "command_force_n" or "command_position_mm"
    double scale = 1.0;
    double offset = 0.0;
    bool has_clamp_min = false;
    bool has_clamp_max = false;
    double clamp_min = 0.0;
    double clamp_max = 0.0;
};

// Native Godot 4.x Node stepping verified MuJoCo 4.1.0 soft-contact MJCF benches.
// Telemetry dictionary keys match soft_contact/mujoco_sidecar.py and
// SoftContactSolverAdapter.apply_external_snapshot() verbatim.
class MuJoCoSoftContactNode : public godot::Node {
    GDCLASS(MuJoCoSoftContactNode, godot::Node)

private:
    mjModel *model_ = nullptr;
    mjData *data_ = nullptr;

    std::string bench_id_;
    std::string force_aggregation_mode_ = "total_workpiece_normal";
    std::string hazard_id_;
    std::string hazard_label_ = "Overload Hazard";

    int workpiece_body_id_ = -1;
    int primary_contact_body_id_ = -1;
    int compliance_qpos_adr_ = -1;

    double contact_area_m2_ = 0.001;
    double hazard_threshold_n_ = 12.0;

    double last_contact_force_n_ = 0.0;
    double peak_force_n_ = 0.0;
    double last_compression_mm_ = 0.0;
    int last_active_contacts_ = 0;
    bool all_finite_ = true;

    std::vector<ActuatorControlBinding> control_bindings_;
    godot::Dictionary last_telemetry_;

    void unload_model();
    void apply_controls(double p_command_force_n, double p_command_position_mm);
    void measure_contact(double &r_force_n, double &r_compression_mm, int &r_active_contacts) const;
    godot::Dictionary build_telemetry();

protected:
    static void _bind_methods();

public:
    MuJoCoSoftContactNode() = default;
    ~MuJoCoSoftContactNode() override;

    bool load_bench_xml(
        const godot::String &p_xml_text,
        const godot::Dictionary &p_bench_meta = godot::Dictionary()
    );
    godot::Dictionary reset_bench();
    godot::Dictionary step_bench(
        double p_command_force_n,
        double p_command_position_mm = 0.0,
        int p_substeps = 25
    );
    godot::Dictionary get_last_telemetry() const;
    godot::String get_mujoco_version() const;
    bool is_bench_loaded() const;
};

}  // namespace living_settlement

#endif  // LIVING_SETTLEMENT_MUJOCO_SOFT_CONTACT_H
