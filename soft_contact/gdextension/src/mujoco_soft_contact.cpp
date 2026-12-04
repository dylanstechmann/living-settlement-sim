#include "mujoco_soft_contact.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace living_settlement {

namespace {

constexpr int kMinSubsteps = 1;
constexpr int kMaxSubsteps = 2000;

double round4(double v) {
    return std::round(v * 10000.0) / 10000.0;
}

double round6(double v) {
    return std::round(v * 1000000.0) / 1000000.0;
}

std::string get_string_or_default(
    const godot::Dictionary &p_dict,
    const char *p_key,
    const std::string &p_default
) {
    if (p_dict.has(p_key) && p_dict[p_key].get_type() == godot::Variant::STRING) {
        const godot::CharString utf8 = godot::String(p_dict[p_key]).utf8();
        return std::string(utf8.get_data());
    }
    return p_default;
}

}  // namespace

MuJoCoSoftContactNode::~MuJoCoSoftContactNode() {
    unload_model();
}

void MuJoCoSoftContactNode::unload_model() {
    if (data_ != nullptr) {
        mj_deleteData(data_);
        data_ = nullptr;
    }
    if (model_ != nullptr) {
        mj_deleteModel(model_);
        model_ = nullptr;
    }
    bench_id_.clear();
    force_aggregation_mode_ = "total_workpiece_normal";
    hazard_id_.clear();
    hazard_label_ = "Overload Hazard";
    workpiece_body_id_ = -1;
    primary_contact_body_id_ = -1;
    compliance_qpos_adr_ = -1;
    contact_area_m2_ = 0.001;
    hazard_threshold_n_ = 12.0;
    last_contact_force_n_ = 0.0;
    peak_force_n_ = 0.0;
    last_compression_mm_ = 0.0;
    last_active_contacts_ = 0;
    all_finite_ = true;
    control_bindings_.clear();
    last_telemetry_ = godot::Dictionary();
}

bool MuJoCoSoftContactNode::load_bench_xml(
    const godot::String &p_xml_text,
    const godot::Dictionary &p_bench_meta
) {
    unload_model();

    const godot::CharString xml_utf8 = p_xml_text.utf8();
    char error_buf[1024] = {0};
    mjSpec *spec = mj_parseXMLString(xml_utf8.get_data(), nullptr, error_buf, sizeof(error_buf));
    if (spec == nullptr) {
        godot::UtilityFunctions::push_error(
            godot::String("MuJoCoSoftContactNode: mj_parseXMLString failed: ") + error_buf
        );
        return false;
    }

    model_ = mj_compile(spec, nullptr);
    if (model_ == nullptr) {
        const char *spec_err = mjs_getError(spec);
        const std::string err_msg = (spec_err != nullptr && spec_err[0] != '\0')
            ? std::string(spec_err)
            : std::string("unknown compile error");
        mj_deleteSpec(spec);
        godot::UtilityFunctions::push_error(
            godot::String("MuJoCoSoftContactNode: mj_compile failed: ") + err_msg.c_str()
        );
        return false;
    }
    mj_deleteSpec(spec);

    data_ = mj_makeData(model_);
    if (data_ == nullptr) {
        unload_model();
        return false;
    }

    bench_id_ = get_string_or_default(p_bench_meta, "id", "custom_bench");
    force_aggregation_mode_ = get_string_or_default(
        p_bench_meta, "force_aggregation_mode", "total_workpiece_normal"
    );
    hazard_id_ = get_string_or_default(p_bench_meta, "hazard_id", "");
    hazard_label_ = get_string_or_default(p_bench_meta, "hazard_label", "Overload Hazard");
    hazard_threshold_n_ = p_bench_meta.has("hazard_threshold_n")
        ? static_cast<double>(p_bench_meta["hazard_threshold_n"])
        : 12.0;
    contact_area_m2_ = p_bench_meta.has("contact_area_m2")
        ? std::max(1e-8, static_cast<double>(p_bench_meta["contact_area_m2"]))
        : 0.001;

    if (p_bench_meta.has("workpiece_body_name") &&
        p_bench_meta["workpiece_body_name"].get_type() == godot::Variant::STRING) {
        const godot::CharString name = godot::String(p_bench_meta["workpiece_body_name"]).utf8();
        workpiece_body_id_ = mj_name2id(model_, mjOBJ_BODY, name.get_data());
    }
    if (p_bench_meta.has("primary_contact_body") &&
        p_bench_meta["primary_contact_body"].get_type() == godot::Variant::STRING) {
        const godot::CharString name = godot::String(p_bench_meta["primary_contact_body"]).utf8();
        primary_contact_body_id_ = mj_name2id(model_, mjOBJ_BODY, name.get_data());
    }
    if (p_bench_meta.has("compliance_joint_name") &&
        p_bench_meta["compliance_joint_name"].get_type() == godot::Variant::STRING) {
        const godot::CharString name = godot::String(p_bench_meta["compliance_joint_name"]).utf8();
        const int jid = mj_name2id(model_, mjOBJ_JOINT, name.get_data());
        if (jid >= 0 && jid < model_->njnt) {
            compliance_qpos_adr_ = model_->jnt_qposadr[jid];
        }
    }

    control_bindings_.clear();
    if (p_bench_meta.has("actuator_control_map") &&
        p_bench_meta["actuator_control_map"].get_type() == godot::Variant::ARRAY) {
        const godot::Array map_arr = p_bench_meta["actuator_control_map"];
        for (int i = 0; i < map_arr.size(); ++i) {
            if (map_arr[i].get_type() != godot::Variant::DICTIONARY) {
                continue;
            }
            const godot::Dictionary item = map_arr[i];
            ActuatorControlBinding b;
            b.input_source = get_string_or_default(item, "input", "command_force_n");
            b.scale = item.has("scale") ? static_cast<double>(item["scale"]) : 1.0;
            b.offset = item.has("offset") ? static_cast<double>(item["offset"]) : 0.0;
            if (item.has("clamp_min")) {
                b.has_clamp_min = true;
                b.clamp_min = static_cast<double>(item["clamp_min"]);
            }
            if (item.has("clamp_max")) {
                b.has_clamp_max = true;
                b.clamp_max = static_cast<double>(item["clamp_max"]);
            }
            control_bindings_.push_back(b);
        }
    } else {
        for (int i = 0; i < model_->nu; ++i) {
            ActuatorControlBinding b;
            b.input_source = "command_force_n";
            b.scale = 1.0;
            b.offset = 0.0;
            control_bindings_.push_back(b);
        }
    }

    reset_bench();
    return true;
}

void MuJoCoSoftContactNode::apply_controls(double p_command_force_n, double p_command_position_mm) {
    if (model_ == nullptr || data_ == nullptr) {
        return;
    }
    // Zero artificial safety lockouts: excessive finite operator forces pass directly to MuJoCo.
    const double safe_force = std::isfinite(p_command_force_n) ? std::max(0.0, p_command_force_n) : 0.0;
    const double safe_pos = std::isfinite(p_command_position_mm) ? p_command_position_mm : 0.0;
    const int count = std::min(static_cast<int>(control_bindings_.size()), model_->nu);
    for (int i = 0; i < count; ++i) {
        const ActuatorControlBinding &b = control_bindings_[static_cast<size_t>(i)];
        double val = (b.input_source == "command_force_n" ? safe_force : safe_pos) * b.scale + b.offset;
        if (b.has_clamp_min) {
            val = std::max(b.clamp_min, val);
        }
        if (b.has_clamp_max) {
            val = std::min(b.clamp_max, val);
        }
        data_->ctrl[i] = static_cast<mjtNum>(std::isfinite(val) ? val : 0.0);
    }
}

void MuJoCoSoftContactNode::measure_contact(
    double &r_force_n,
    double &r_compression_mm,
    int &r_active_contacts
) const {
    double total_fn = 0.0;
    double primary_fn = 0.0;
    double max_pen_m = 0.0;
    int active = 0;
    mjtNum c_force[6] = {0};

    for (int i = 0; i < data_->ncon; ++i) {
        const mjContact &c = data_->contact[i];
        if (c.geom1 < 0 || c.geom1 >= model_->ngeom || c.geom2 < 0 || c.geom2 >= model_->ngeom) {
            continue;
        }
        const int b1 = model_->geom_bodyid[c.geom1];
        const int b2 = model_->geom_bodyid[c.geom2];
        if (workpiece_body_id_ >= 0 && b1 != workpiece_body_id_ && b2 != workpiece_body_id_) {
            continue;
        }
        const int other_body = (b1 == workpiece_body_id_) ? b2 : b1;
        mj_contactForce(model_, data_, i, c_force);
        const double fn = std::fabs(static_cast<double>(c_force[0]));
        total_fn += fn;
        if (other_body == primary_contact_body_id_) {
            primary_fn += fn;
        }
        const double pen = std::max(0.0, -static_cast<double>(c.dist));
        if (pen > max_pen_m) {
            max_pen_m = pen;
        }
        ++active;
    }

    if (force_aggregation_mode_ == "bilateral_average") {
        r_force_n = 0.5 * total_fn;
    } else if (force_aggregation_mode_ == "primary_body_normal") {
        r_force_n = primary_fn;
    } else {
        r_force_n = total_fn;
    }

    double compliance_m = 0.0;
    if (compliance_qpos_adr_ >= 0 && compliance_qpos_adr_ < model_->nq) {
        compliance_m = std::max(0.0, static_cast<double>(data_->qpos[compliance_qpos_adr_]));
    }
    r_compression_mm = (max_pen_m + compliance_m) * 1000.0;
    r_active_contacts = active;
}

godot::Dictionary MuJoCoSoftContactNode::reset_bench() {
    if (model_ == nullptr || data_ == nullptr) {
        return godot::Dictionary();
    }
    mj_resetData(model_, data_);
    mj_forward(model_, data_);
    last_contact_force_n_ = 0.0;
    peak_force_n_ = 0.0;
    last_compression_mm_ = 0.0;
    last_active_contacts_ = 0;
    all_finite_ = true;
    last_telemetry_ = build_telemetry();
    return last_telemetry_;
}

godot::Dictionary MuJoCoSoftContactNode::step_bench(
    double p_command_force_n,
    double p_command_position_mm,
    int p_substeps
) {
    if (model_ == nullptr || data_ == nullptr) {
        return godot::Dictionary();
    }
    const int steps = std::clamp(p_substeps, kMinSubsteps, kMaxSubsteps);
    apply_controls(p_command_force_n, p_command_position_mm);

    for (int s = 0; s < steps; ++s) {
        mj_step(model_, data_);
        for (int i = 0; i < model_->nq; ++i) {
            if (!std::isfinite(static_cast<double>(data_->qpos[i]))) {
                all_finite_ = false;
            }
        }
        for (int i = 0; i < model_->nv; ++i) {
            if (!std::isfinite(static_cast<double>(data_->qvel[i]))) {
                all_finite_ = false;
            }
        }
        for (int i = 0; i < model_->nsensordata; ++i) {
            if (!std::isfinite(static_cast<double>(data_->sensordata[i]))) {
                all_finite_ = false;
            }
        }
        if (!all_finite_) {
            break;
        }
        double cur_f = 0.0;
        double cur_comp = 0.0;
        int cur_ncon = 0;
        measure_contact(cur_f, cur_comp, cur_ncon);
        last_contact_force_n_ = cur_f;
        last_compression_mm_ = cur_comp;
        last_active_contacts_ = cur_ncon;
        if (cur_f > peak_force_n_) {
            peak_force_n_ = cur_f;
        }
    }

    last_telemetry_ = build_telemetry();
    return last_telemetry_;
}

godot::Dictionary MuJoCoSoftContactNode::build_telemetry() {
    godot::Dictionary d;
    if (model_ == nullptr || data_ == nullptr) {
        return d;
    }
    const double pressure_kpa = (last_contact_force_n_ / contact_area_m2_) / 1000.0;
    const double comp_mm = round4(last_compression_mm_);
    const bool hazard_triggered = peak_force_n_ > hazard_threshold_n_;

    godot::Array qpos_arr;
    for (int i = 0; i < model_->nq; ++i) {
        qpos_arr.push_back(round6(static_cast<double>(data_->qpos[i])));
    }
    godot::Array sensor_arr;
    for (int i = 0; i < model_->nsensordata; ++i) {
        sensor_arr.push_back(round6(static_cast<double>(data_->sensordata[i])));
    }

    d["backend"] = godot::String("mujoco_native_gdextension");
    d["mujoco_version"] = get_mujoco_version();
    d["bench_id"] = godot::String(bench_id_.c_str());
    d["sim_time_s"] = round6(static_cast<double>(data_->time));
    d["contact_force_n"] = round4(last_contact_force_n_);
    d["peak_force_n"] = round4(peak_force_n_);
    d["compression_mm"] = comp_mm;
    d["indentation_mm"] = comp_mm;
    d["contact_pressure_kpa"] = round4(pressure_kpa);
    d["active_contacts"] = last_active_contacts_;
    d["ncon"] = last_active_contacts_;
    d["hazard_triggered"] = hazard_triggered;
    d["hazard_id"] = godot::String(hazard_id_.c_str());
    d["hazard_label"] = godot::String(hazard_label_.c_str());
    d["hazard_threshold_n"] = round4(hazard_threshold_n_);
    d["joint_positions"] = qpos_arr;
    d["qpos"] = qpos_arr;
    d["sensor_values"] = sensor_arr;
    d["all_finite"] = all_finite_;
    return d;
}

godot::Dictionary MuJoCoSoftContactNode::get_last_telemetry() const {
    return last_telemetry_;
}

godot::String MuJoCoSoftContactNode::get_mujoco_version() const {
    const char *ver = mj_versionString();
    return godot::String(ver != nullptr ? ver : "unknown");
}

bool MuJoCoSoftContactNode::is_bench_loaded() const {
    return model_ != nullptr && data_ != nullptr;
}

void MuJoCoSoftContactNode::_bind_methods() {
    godot::ClassDB::bind_method(
        godot::D_METHOD("load_bench_xml", "xml_text", "bench_meta"),
        &MuJoCoSoftContactNode::load_bench_xml,
        DEFVAL(godot::Dictionary())
    );
    godot::ClassDB::bind_method(
        godot::D_METHOD("reset_bench"),
        &MuJoCoSoftContactNode::reset_bench
    );
    godot::ClassDB::bind_method(
        godot::D_METHOD("step_bench", "command_force_n", "command_position_mm", "substeps"),
        &MuJoCoSoftContactNode::step_bench,
        DEFVAL(0.0),
        DEFVAL(25)
    );
    godot::ClassDB::bind_method(
        godot::D_METHOD("get_last_telemetry"),
        &MuJoCoSoftContactNode::get_last_telemetry
    );
    godot::ClassDB::bind_method(
        godot::D_METHOD("get_mujoco_version"),
        &MuJoCoSoftContactNode::get_mujoco_version
    );
    godot::ClassDB::bind_method(
        godot::D_METHOD("is_bench_loaded"),
        &MuJoCoSoftContactNode::is_bench_loaded
    );
}

void initialize_mujoco_soft_contact_module(godot::ModuleInitializationLevel p_level) {
    if (p_level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
    godot::ClassDB::register_class<MuJoCoSoftContactNode>();
}

void uninitialize_mujoco_soft_contact_module(godot::ModuleInitializationLevel p_level) {
    if (p_level != godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
        return;
    }
}

}  // namespace living_settlement

extern "C" {

GDExtensionBool GDE_EXPORT mujoco_soft_contact_library_init(
    GDExtensionInterfaceGetProcAddress p_get_proc_address,
    const GDExtensionClassLibraryPtr p_library,
    GDExtensionInitialization *r_initialization
) {
    godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
    init_obj.register_initializer(living_settlement::initialize_mujoco_soft_contact_module);
    init_obj.register_terminator(living_settlement::uninitialize_mujoco_soft_contact_module);
    init_obj.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
    return init_obj.init();
}

}  // extern "C"
