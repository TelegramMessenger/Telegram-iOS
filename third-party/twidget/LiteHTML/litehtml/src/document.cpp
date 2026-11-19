#include <set>
#include "html.h"
#include "document.h"
#include <string_view>
#include <unordered_set>
#include "document_container.h"
#include "css_parser.h" // Telegram (VENDOR.md edit 29.3): normalize, for a <style media> prelude
#include "el_anchor.h"
#include "el_base.h"
#include "el_before_after.h" // Telegram (VENDOR.md edit 115)
#include "el_body.h"
#include "el_break.h"
#include "el_cdata.h"
#include "el_comment.h"
#include "el_div.h"
#include "el_font.h"
#include "el_form.h"
#include "el_svg.h"
#include "el_image.h"
#include <unordered_set>
#include <map>
#include "el_link.h"
#include "el_para.h"
#include "el_script.h"
#include "el_space.h"
#include "el_style.h"
#include "el_table.h"
#include "el_td.h"
#include "el_text.h"
#include "el_title.h"
#include "el_tr.h"
#include "gumbo.h"
#include "html_tag.h"
#include "render_block.h"
#include "render_block_context.h"
#include "render_flex.h"
#include "render_grid.h"
#include "render_inline.h"
#include "render_item.h"
#include "render_inline_context.h"
#include "render_table.h"
#include "stylesheet.h"
#include "types.h"

#include <cstdlib>
#include <iterator>
#include <mutex>
#include <typeinfo>
#include <string>
#include <unordered_map>

namespace litehtml
{

    document::document(document_container* container)
    {
        m_container = container;
    }

    document::~document()
    {
        // Telegram (VENDOR.md edit 18): the selector-step session points into this document.
        if(m_step_session_open)
            set_selector_step_session(nullptr);
        m_over_element = m_active_element = nullptr;
        if(m_container)
        {
            for(auto& font : m_fonts)
            {
                m_container->delete_font(font.second.font);
            }
        }
    }

    document::ptr document::createFromString(const estring& str, document_container* container,
                                             const std::string& master_styles, const std::string& user_styles)
    {
        // Create litehtml::document
        document::ptr doc = std::make_shared<document>(container);

        // Parse document into GumboOutput
        GumboOutput* output = doc->parse_html(str);

        // mode must be set before doc->create_node because it is used in html_tag::set_attr
        switch(output->document->v.document.doc_type_quirks_mode)
        {
        case GUMBO_DOCTYPE_NO_QUIRKS:
            doc->m_mode = no_quirks_mode;
            break;
        case GUMBO_DOCTYPE_QUIRKS:
            doc->m_mode = quirks_mode;
            break;
        case GUMBO_DOCTYPE_LIMITED_QUIRKS:
            doc->m_mode = limited_quirks_mode;
            break;
        }

        // Create litehtml::elements.
        elements_list root_elements;
        doc->create_node(output->root, root_elements, true, true);
        element::ptr root;
        if(!root_elements.empty())
        {
            root = root_elements.back();
        }

        // Destroy GumboOutput
        gumbo_destroy_output(&kGumboDefaultOptions, output);

        doc->finalize_from_external_root(root, master_styles, user_styles);

        return doc;
    }

    namespace
    {
        bool mentions_counters(const std::string& text)
        {
            for(size_t i = 0; i + 7 <= text.size(); i++)
            {
                if((text[i] | 0x20) != 'c' || t_strncasecmp(text.data() + i, "counter", 7) != 0)
                    continue;
                const size_t next = i + 7;
                if(next < text.size() && (text[next] == '-' || text[next] == '(' || ((text[next] | 0x20) == 's')))
                    return true;
            }
            return false;
        }

        struct selector_names
        {
            std::unordered_set<string_id>& classes;
            std::unordered_set<string_id>& ids;
            std::unordered_set<string_id>& attrs;
            std::unordered_set<string_id>& pseudo; // Telegram (VENDOR.md edit 75)
        };

        void collect_ancestor_names(const css_selector& selector, bool self, selector_names& names)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                const bool ancestor = !self || sel != &selector;
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    // Telegram (VENDOR.md edit 75): a pseudo-class whose change reaches the subject's descendants or siblings.
                    if(ancestor && attr.type == select_pseudo_class)
                        names.pseudo.insert(attr.name);
                    if(ancestor)
                    {
                        if(attr.type == select_class)
                            names.classes.insert(attr.name);
                        else if(attr.type == select_id)
                            names.ids.insert(attr.name);
                        else if(attr.type == select_attr)
                            names.attrs.insert(attr.name);
                        else if(attr.type == select_pseudo_class && attr.name == _checked_)
                        {
                            names.attrs.insert(_id("checked"));
                            names.attrs.insert(_id("selected"));
                        } else if(attr.type == select_pseudo_class && (attr.name == _disabled_ || attr.name == _enabled_))
                            names.attrs.insert(_id("disabled"));
                        else if(attr.type == select_pseudo_class && attr.name == _link_)
                            names.attrs.insert(_id("href")); // Telegram (VENDOR.md edit 17): el_anchor pushes :link for an href
                    }
                    // Telegram (VENDOR.md edit 31.4): :lang() reads the lang attribute of the subject and its ancestors.
                    if(attr.type == select_pseudo_class && attr.name == _lang_)
                        names.attrs.insert(_id("lang"));
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner)
                            collect_ancestor_names(*inner, !ancestor, names);
                    }
                }
            }
        }

        // Telegram (VENDOR.md edit 75): the pseudo-classes `selector` names anywhere (inside :not(), :is() too).
        void collect_pseudo_classes(const css_selector& selector, std::unordered_set<string_id>& names)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_pseudo_class)
                        names.insert(attr.name);
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner)
                            collect_pseudo_classes(*inner, names);
                    }
                }
            }
        }

        // Telegram (VENDOR.md edit 77): the classes, ids and attribute names `selector` names anywhere (inside :not(),
        // :is() too), with the attributes the pseudo-classes read (as collect_ancestor_names maps them).
        void collect_names(const css_selector& selector, std::unordered_set<string_id>& classes,
                           std::unordered_set<string_id>& ids, std::unordered_set<string_id>& attrs)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_class)
                        classes.insert(attr.name);
                    else if(attr.type == select_id)
                        ids.insert(attr.name);
                    else if(attr.type == select_attr)
                        attrs.insert(attr.name);
                    else if(attr.type == select_pseudo_class && attr.name == _checked_)
                    {
                        attrs.insert(_id("checked"));
                        attrs.insert(_id("selected"));
                    } else if(attr.type == select_pseudo_class && (attr.name == _disabled_ || attr.name == _enabled_))
                        attrs.insert(_id("disabled"));
                    else if(attr.type == select_pseudo_class && attr.name == _link_)
                        attrs.insert(_id("href"));
                    else if(attr.type == select_pseudo_class && attr.name == _lang_)
                        attrs.insert(_id("lang"));
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner)
                            collect_names(*inner, classes, ids, attrs);
                    }
                }
            }
        }

        // Telegram (VENDOR.md edit 31.5): whether `selector` uses :empty anywhere (inside :not(), :is() too).
        bool uses_empty(const css_selector& selector)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_pseudo_class && attr.name == _empty_)
                        return true;
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner && uses_empty(*inner))
                            return true;
                    }
                }
            }
            return false;
        }

        void scan_selector(const css_selector& selector, bool& attributes, bool& positions)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                if(sel->m_left && (sel->m_combinator == combinator_adjacent_sibling || sel->m_combinator == combinator_general_sibling))
                {
                    attributes = true;
                    positions  = true;
                }
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_pseudo_class)
                    {
                        switch(attr.name)
                        {
                        case _only_child_:
                        case _only_of_type_:
                        case _first_child_:
                        case _first_of_type_:
                        case _last_child_:
                        case _last_of_type_:
                        case _nth_child_:
                        case _nth_of_type_:
                        case _nth_last_child_:
                        case _nth_last_of_type_:
                            positions = true;
                            if(!attr.selector_list.empty())
                                attributes = true;
                            break;
                        default:
                            break;
                        }
                    }
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner)
                            scan_selector(*inner, attributes, positions);
                    }
                }
            }
        }
    }

    namespace
    {
        // Telegram (VENDOR.md edit 42): scan_selector, telling a positional pseudo-class in the subject compound (or in a
        // selector list inside it) from one anywhere else: `subject_positions` for the first, `positions` for the second.
        // Edit 124: `generated_siblings` when a type-less subject compound with no pseudo-element, at the top or in a
        // selector list inside one (`div > :is(span + *)`), is just right of a sibling combinator: such a rule can match a
        // ::before or an ::after by its place among its owner's children (`typeless`: the compounds around it can too).
        void scan_positions(const css_selector& selector, bool& attributes, bool& positions, bool& subject_positions,
                            bool& backward, bool& backward_of, bool subject, bool& generated_siblings, bool typeless)
        {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                const bool here = subject && sel == &selector;
                const bool reads_place = here && typeless && sel->m_right.m_tag == star_id &&
                                  std::none_of(sel->m_right.m_attrs.begin(), sel->m_right.m_attrs.end(),
                                               [](const css_attribute_selector& a) { return a.type == select_pseudo_element; });
                if(sel->m_left && (sel->m_combinator == combinator_adjacent_sibling || sel->m_combinator == combinator_general_sibling))
                {
                    attributes = true;
                    positions  = true;
                    if(reads_place)
                        generated_siblings = true;
                }
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_pseudo_class)
                    {
                        switch(attr.name)
                        {
                        case _only_child_:
                        case _only_of_type_:
                        case _first_child_:
                        case _first_of_type_:
                        case _last_child_:
                        case _last_of_type_:
                        case _nth_child_:
                        case _nth_of_type_:
                        case _nth_last_child_:
                        case _nth_last_of_type_:
                            (here ? subject_positions : positions) = true;
                            if(!attr.selector_list.empty())
                                attributes = true;
                            // Telegram (VENDOR.md edit 90): one that reads the following siblings.
                            if(!here && (attr.name == _last_child_ || attr.name == _last_of_type_ ||
                                         attr.name == _only_child_ || attr.name == _only_of_type_ ||
                                         attr.name == _nth_last_child_ || attr.name == _nth_last_of_type_))
                                backward = true;
                            if(!attr.selector_list.empty() &&
                               (attr.name == _nth_last_child_ || attr.name == _nth_last_of_type_))
                                backward_of = true;
                            break;
                        default:
                            break;
                        }
                    }
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner)
                            scan_positions(*inner, attributes, positions, subject_positions, backward, backward_of, here,
                                           generated_siblings, reads_place);
                    }
                }
            }
        }
    } // namespace

    static std::vector<std::pair<std::string, std::string>> split_style_declarations(const std::string& text)
    {
        std::vector<std::pair<std::string, std::string>> out;
        size_t start = 0;
        int    depth = 0;
        char   quote = 0;
        for(size_t i = 0; i <= text.size(); i++)
        {
            const char c = i < text.size() ? text[i] : ';';
            if(quote)
            {
                if(c == quote)
                    quote = 0;
                continue;
            }
            if(c == '"' || c == '\'')
                quote = c;
            else if(c == '(')
                depth++;
            else if(c == ')')
                depth--;
            else if(c == ';' && depth <= 0)
            {
                std::string decl = text.substr(start, i - start);
                start = i + 1;
                size_t colon = decl.find(':');
                if(colon == std::string::npos)
                {
                    if(decl.find_first_not_of(" \t\n") != std::string::npos)
                        out.emplace_back(decl, std::string());
                    continue;
                }
                size_t a = decl.find_first_not_of(" \t\n"), b = decl.find_last_not_of(" \t\n", colon - 1);
                std::string name = a == std::string::npos || a >= colon ? std::string() : decl.substr(a, b - a + 1);
                out.emplace_back(name, decl.substr(colon + 1));
            }
        }
        return out;
    }

    // Properties no render item's making reads, only paint (and a form control's look, edit 104's corners): a restyle that
    // changes only these, or those of the kept sets below, keeps the render tree.
    static bool paint_only_property(const std::string& name)
    {
        static const std::unordered_set<std::string>& paint = *new std::unordered_set<std::string>{
            "color", "background", "background-color", "background-image", "background-position", "background-repeat",
            "opacity", "transform", "transform-origin", "box-shadow", "text-shadow", "filter", "outline", "outline-color",
            "outline-width", "outline-style", "outline-offset", "visibility", "fill", "fill-opacity", "stroke", "stroke-opacity",
            // Telegram (VENDOR.md edit 93): the background shorthand's other longhands, read only by draw_background (the
            // image's base URL also by its load, at compute_styles).
            "background-attachment", "background-clip", "background-origin", "background-size", "background-image-baseurl",
            "background-position-x", "background-position-y",
            "stroke-width", "stroke-dasharray", "stroke-dashoffset", "stop-color", "stop-opacity", "border-color",
            "border-top-color", "border-right-color", "border-bottom-color", "border-left-color", "text-decoration-color",
            "caret-color", "cursor", "-lh-anim",
            // Telegram (VENDOR.md edit 99): read only by a form control's paint (el_form.cpp).
            "accent-color",
            // Telegram (VENDOR.md edit 104): the corners, read by paint (a background's, the borders', a shadow's, an
            // overflow clip's and a backdrop's) and by a form control's choice of its native look, whose padding the
            // restyle's relayout reads (el_form.cpp's authored_box); a rule stores the shorthand as each corner's -x and -y
            // halves.
            "border-radius", "border-top-left-radius", "border-top-right-radius", "border-bottom-right-radius",
            "border-bottom-left-radius", "border-top-left-radius-x", "border-top-left-radius-y", "border-top-right-radius-x",
            "border-top-right-radius-y", "border-bottom-right-radius-x", "border-bottom-right-radius-y",
            "border-bottom-left-radius-x", "border-bottom-left-radius-y"};
        return paint.count(name) != 0;
    }

    // Telegram (VENDOR.md edit 63): a property only layout reads: a box's size, margins, padding, offsets, gaps and flex
    // sizes, and (edit 93) its border widths and styles. Making a render item reads display, position, float,
    // list-style-type, white-space and flex-direction to choose and shape it; what else it takes of style (the outlines
    // its constructor reads, a table's cell borders and widths) restyle_after_patch reads again (read_kept_items). So a
    // change of these keeps the render tree on any box; the restyle marks the box's layout dirty.
    static bool geometry_only_property(const std::string& name)
    {
        static const std::unordered_set<std::string>& geometry = *new std::unordered_set<std::string>{
            "width", "height", "min-width", "min-height", "max-width", "max-height", "margin", "margin-top", "margin-right",
            "margin-bottom", "margin-left", "padding", "padding-top", "padding-right", "padding-bottom", "padding-left",
            "top", "right", "bottom", "left", "inset", "gap", "row-gap", "column-gap", "flex-grow", "flex-shrink",
            "flex-basis", "border", "border-width", "border-style", "border-top", "border-right", "border-bottom",
            "border-left", "border-top-width", "border-right-width", "border-bottom-width", "border-left-width",
            "border-top-style", "border-right-style", "border-bottom-style", "border-left-style",
            // Telegram (VENDOR.md edit 99): the shorthand of flex-grow, -shrink and -basis, as declared with a var().
            "flex"};
        return geometry.count(name) != 0;
    }

    // Telegram (VENDOR.md edit 93): a property that text measurement and layout read, never the making of render items: a
    // change of it keeps the render tree on any box. The text it reaches measures again for its new font
    // (el_text::compute_styles), and restyle_after_patch reads again what making the items took of style (read_kept_items).
    // font-variant, which the font shorthand sets, litehtml parses and reads nowhere.
    static bool text_property(const std::string& name)
    {
        static const std::unordered_set<std::string>& text = *new std::unordered_set<std::string>{
            "font", "font-family", "font-size", "font-style", "font-variant", "font-weight", "line-height", "letter-spacing",
            "word-spacing", "text-align", "text-indent", "text-transform", "text-decoration", "text-decoration-line",
            "text-decoration-style", "text-decoration-thickness", "vertical-align"};
        return text.count(name) != 0;
    }

    // Telegram (VENDOR.md edit 93): a property litehtml keeps only as a raw declaration for the runtime (style.cpp's
    // raw_declaration_names: an animation's and a transition's, which WidgetRuntime's style-change step reads), which
    // neither the render tree nor paint reads: a change of it keeps the tree.
    static bool unrendered_property(const std::string& name)
    {
        static const std::unordered_set<std::string>& unrendered = *new std::unordered_set<std::string>{
            "animation", "animation-name", "animation-duration", "animation-timing-function", "animation-delay",
            "animation-iteration-count", "animation-direction", "animation-fill-mode", "animation-play-state", "transition",
            "transition-property", "transition-duration", "transition-timing-function", "transition-delay"};
        // Telegram (VENDOR.md edit 99): the logical box properties (border-, margin-, padding- and inset-, -inline and
        // -block, with their longhands), which litehtml parses into nothing.
        for(const char* family : {"border-inline", "border-block", "margin-inline", "margin-block", "padding-inline",
                                  "padding-block", "inset-inline", "inset-block"})
        {
            if(name.compare(0, std::strlen(family), family) == 0)
                return true;
        }
        return unrendered.count(name) != 0;
    }

    // Telegram (VENDOR.md edit 27): whether a change of the property can change paint order or start or end a paint
    // group (commit_patch tells the render observer).
    static bool paint_order_property(const std::string& property)
    {
        return property == "opacity" || property == "transform" || property == "transform-origin" || property == "filter" ||
               property == "visibility" || property == "-lh-anim";
    }

    // Telegram (VENDOR.md edit 27): the properties whose declaration one text has and the other has not, or has with
    // another value.
    static std::vector<std::string> changed_declarations(const std::string& before, const std::string& after)
    {
        // Telegram (VENDOR.md edit 62): a value without the whitespace around it, so that a re-serialization (CSSOM
        // writes `width: 40px;` for `width:40px`) changes nothing.
        auto trimmed = [](const std::string& value) {
            const size_t a = value.find_first_not_of(" \t\n");
            return a == std::string::npos ? std::string() : value.substr(a, value.find_last_not_of(" \t\n") - a + 1);
        };
        std::map<std::string, std::string> left, right;
        for(const auto& d : split_style_declarations(before))
            left[d.first] = trimmed(d.second);
        for(const auto& d : split_style_declarations(after))
            right[d.first] = trimmed(d.second);
        std::vector<std::string> changed;
        for(const auto& d : left)
        {
            auto it = right.find(d.first);
            if(it == right.end() || it->second != d.second)
                changed.push_back(d.first);
        }
        for(const auto& d : right)
        {
            if(!left.count(d.first))
                changed.push_back(d.first);
        }
        return changed;
    }

    namespace
    {
    }

    bool document::take_table_cells(int count)
    {
        if(m_table_cells + count > max_table_cells)
        {
            if(!m_table_limited)
            {
                m_table_limited = true;
                if(!m_table_quiet) // Telegram (VENDOR.md edit 84)
                    m_container->sanitizer_limit("table");
            }
            return false;
        }
        m_table_cells += count;
        return true;
    }

    // Telegram (VENDOR.md edit 10).
    bool document::text_element_allowed()
    {
#if 0
        if(m_text_elements < max_text_elements + m_text_allowance)
            return true;
#else
        // Telegram (VENDOR.md edit 17): a patch session does not count the pieces it replaced or forgot.
        if(m_text_elements - m_patch_released < max_text_elements + m_text_allowance)
            return true;
#endif
        m_text_refusals++; // Telegram (VENDOR.md edit 115)
        // Telegram (VENDOR.md edit 115): outside every match (the commit's styling of an inserted subtree), a refusal
        // while the session watches cut in the patch's order.
        if(m_generated_watch && m_rematching == 0)
            m_generated_changed = true;
        if(!m_text_limited)
        {
            m_text_limited = true;
            m_container->sanitizer_limit("text");
            note_style_pass_limit("text"); // Telegram (VENDOR.md edit 84)
        }
        return false;
    }

    // Telegram (VENDOR.md edit 19).
    bool document::pseudo_element_allowed()
    {
        // Telegram (VENDOR.md edit 84): not the pseudo-elements the patch session released (held to its commit).
        if(m_build_elements + m_pseudo_elements - m_patch_pseudo_released < max_build_elements)
            return true;
        m_pseudo_refusals++; // Telegram (VENDOR.md edit 115)
        if(m_generated_watch && m_rematching == 0)
            m_generated_changed = true;
        if(!m_pseudo_limited)
        {
            m_pseudo_limited = true;
            m_container->sanitizer_limit("elements");
            note_style_pass_limit("elements"); // Telegram (VENDOR.md edit 84)
        }
        return false;
    }

    void document::forget_positions()
    {
        if(!m_root_render)
            return;
        // Telegram (VENDOR.md edit 20): what the observer compares when the layout ends is what was there before this.
        if(m_render_observer)
        {
            if(layout_cache_enabled())
            {
                for(render_item* item : m_layout_marked)
                    item->observe_geometry();
            } else
            {
                std::vector<render_item*> observed{m_root_render.get()};
                while(!observed.empty())
                {
                    render_item* item = observed.back();
                    observed.pop_back();
                    item->observe_geometry();
                    for(const auto& child : item->children())
                        observed.push_back(child.get());
                }
            }
        }
        if(layout_cache_enabled())
        {
            for(render_item* item : m_layout_marked)
                item->pos() = position();
            m_layout_marked.clear();
            return;
        }
        std::vector<render_item*> pending{m_root_render.get()};
        while(!pending.empty())
        {
            render_item* item = pending.back();
            pending.pop_back();
            item->pos() = position();
            for(const auto& child : item->children())
                pending.push_back(child.get());
        }
    }

    bool document::replace_text_renderers(const std::vector<element::ptr>& current,
                                          const elements_list& replacement)
    {
#if 0
        if(current.empty() || replacement.empty())
            return false;
        auto owner = current.front()->parent();
        if(!owner || owner->children().size() != replacement.size() ||
           !std::equal(owner->children().begin(), owner->children().end(), replacement.begin()))
            return false;
        std::shared_ptr<render_item> target;
        owner->run_on_renderers([&](const std::shared_ptr<render_item>& item) {
            if(!std::dynamic_pointer_cast<render_item_inline_context>(item) || item->children().size() != current.size())
                return true;
            auto root = item;
            while(auto parent = root->parent())
                root = parent;
            if(root != m_root_render)
                return true;
            auto old = current.begin();
            for(const auto& child : item->children())
            {
                if(child->src_el() != *old++)
                    return true;
            }
            target = item;
            return false;
        });
        if(!target)
            return false;
        for(const auto& child : target->children())
            m_layout_marked.erase(std::remove(m_layout_marked.begin(), m_layout_marked.end(), child.get()), m_layout_marked.end());
        // Telegram (VENDOR.md edit 20): the inline context's old pieces go, its new ones come, and its text was replaced.
        if(m_render_observer)
        {
            for(const auto& child : target->children())
            {
                m_observed.erase(std::remove(m_observed.begin(), m_observed.end(), child.get()), m_observed.end());
                m_render_observer->item_removed(child.get());
            }
        }
        target->children().clear();
        for(const auto& child : replacement)
            target->add_child(child->create_render_item(target)->init());
        if(m_render_observer)
        {
            for(const auto& child : target->children())
                m_render_observer->item_added(child);
            m_render_observer->text_replaced(target.get());
        }
        target->mark_layout_dirty();
        m_render_tree_serial++;
        return true;
    #else
        // Telegram (VENDOR.md edit 16, amended): the old pieces' renderers are a run among the children of their owner's
        // render item, which is the owner's inline context (a <p>'s text) or an inline element's own item (a <span>'s, a
        // <b>'s, whose pieces its inline context lays out), beside other children or not (an element, a ::before). The
        // run is replaced, nothing else; the owner's children, which hold the replacement already, must match the item's
        // children one for one afterwards.
        if(current.empty() || replacement.empty())
            return false;
        auto owner = current.front()->parent();
        if(!owner)
            return false;
        std::shared_ptr<render_item>                          target;
        std::list<std::shared_ptr<render_item>>::iterator run;
        owner->run_on_renderers([&](const std::shared_ptr<render_item>& item) {
            auto root = item;
            while(auto parent = root->parent())
                root = parent;
            if(root != m_root_render || item->src_el() != owner)
                return true;
            // An inline context, or an inline element's own item, which its inline context lays out: nothing else.
            if(!std::dynamic_pointer_cast<render_item_inline_context>(item) &&
               !(owner->css().get_display() == display_inline && std::dynamic_pointer_cast<render_item_inline>(item)))
                return true;
            auto& kids = item->children();
            for(auto at = kids.begin(); at != kids.end(); ++at)
            {
                auto probe = at;
                auto old   = current.begin();
                while(probe != kids.end() && old != current.end() && (*probe)->src_el() == *old)
                {
                    ++probe;
                    ++old;
                }
                if(old == current.end())
                {
                    target = item;
                    run    = at;
                    return false;
                }
            }
            return true;
        });
        if(!target)
            return false;
        auto& kids = target->children();
        // One for one: the item's children before the run, the replacement, and those after it are the owner's.
        if(kids.size() - current.size() + replacement.size() != owner->children().size())
            return false;
        {
            auto el = owner->children().begin();
            for(auto at = kids.begin(); at != run; ++at, ++el)
            {
                if((*at)->src_el() != *el)
                    return false;
            }
            for(const auto& piece : replacement)
            {
                if(*el++ != piece)
                    return false;
            }
            auto after = run;
            std::advance(after, current.size());
            for(auto at = after; at != kids.end(); ++at, ++el)
            {
                if((*at)->src_el() != *el)
                    return false;
            }
        }
        auto after = run;
        std::advance(after, current.size());
        for(auto at = run; at != after; ++at)
            m_layout_marked.erase(std::remove(m_layout_marked.begin(), m_layout_marked.end(), at->get()), m_layout_marked.end());
        // Telegram (VENDOR.md edit 20): the run's old pieces go, its new ones come, and the item's text was replaced.
        if(m_render_observer)
        {
            for(auto at = run; at != after; ++at)
            {
                m_observed.erase(std::remove(m_observed.begin(), m_observed.end(), at->get()), m_observed.end());
                m_render_observer->item_removed(at->get());
            }
        }
        std::vector<std::shared_ptr<render_item>> added;
        added.reserve(replacement.size());
        auto at = kids.erase(run, after);
        for(const auto& child : replacement)
        {
            auto item = child->create_render_item(target)->init();
            item->parent(target);
            kids.insert(at, item);
            added.push_back(item);
        }
        if(m_render_observer)
        {
            for(const auto& item : added)
                m_render_observer->item_added(item);
            m_render_observer->text_replaced(target.get());
        }
        target->mark_layout_dirty();
        m_render_tree_serial++;
        return true;
#endif
    }

    void document::restyle_after_patch(const std::vector<element::ptr>& restyle, const std::vector<element::ptr>& new_text,
                                       bool keep_tree, const std::vector<element::ptr>& retext,
                                       const std::unordered_set<const element*>& background_only)
    {
        invalidate_paint();
        m_share_cache.clear();
        std::unordered_set<const element*> pending;
        for(const auto& el : restyle)
        {
            if(auto tag = std::dynamic_pointer_cast<html_tag>(el))
                tag->restore_base_style();
            pending.insert(el.get());
        }
        for(const auto& el : new_text)
            pending.insert(el.get());
        for(const auto& el : retext)
            pending.insert(el.get());
        auto covered = [&pending](const element::ptr& el) {
            for(auto p = el->parent(); p; p = p->parent())
            {
                if(pending.count(p.get()))
                    return true;
            }
            return false;
        };
        if(!keep_tree || !new_text.empty())
            m_layout_before_valid = false;
        const bool positioned_fresh = keep_tree && new_text.empty() && m_positioned_epoch == m_style_epoch &&
                                      m_positioned_tree == m_render_tree_serial;
        // Telegram (VENDOR.md edit 87): what add_positioned reads of each element: its position, and whether it holds
        // the positioned boxes inside it (a transform, contain: layout or paint).
        auto holds_positioned = [](const element* el) {
            return !el->css().get_transform().empty() || el->css().contains(contain_layout | contain_paint);
        };
        std::vector<std::tuple<const element*, element_position, bool>> positions;
        auto collect_positions = [&positions, &holds_positioned](const element::ptr& root) {
            std::vector<const element*> stack{root.get()};
            while(!stack.empty())
            {
                const element* el = stack.back();
                stack.pop_back();
                positions.emplace_back(el, el->css().get_position(), holds_positioned(el));
                for(const auto& child : el->children())
                    stack.push_back(child.get());
            }
        };
        std::vector<element::ptr> roots;
        for(const auto& list : {&restyle, &new_text, &retext})
        {
            for(const auto& el : *list)
            {
                if(!covered(el))
                    roots.push_back(el);
            }
        }
        if(positioned_fresh)
        {
            for(const auto& el : roots)
                collect_positions(el);
        }
        for(const auto& el : roots)
        {
            if(background_only.count(el.get()))
                std::static_pointer_cast<html_tag>(el)->compute_background_style();
            else
                el->compute_styles(true);
        }
        // Telegram (VENDOR.md edit 93): a kept item holds what its making took of style. A root a replacement makes again
        // later is read in vain, and harmlessly.
        for(const auto& el : roots)
        {
            if(!background_only.count(el.get()))
                read_kept_items(el);
        }
        if(positioned_fresh)
        {
            bool same = true;
            for(const auto& [el, position, holds] : positions)
            {
                if(el->css().get_position() != position || holds_positioned(el) != holds)
                {
                    same = false;
                    break;
                }
            }
            if(same)
                m_positioned_epoch = m_style_epoch;
        }

    }

    void document::read_kept_items(const element::ptr& root)
    {
        if(!m_root_render)
            return;
        auto anonymous = [](const render_item& item) {
            const auto tag = std::dynamic_pointer_cast<html_tag>(item.src_el());
            return tag && tag->anonymous_box();
        };
        const style_display display    = root->css().get_display();
        const bool         table_part = display == display_table_cell || display == display_table_row ||
                                display == display_table_row_group || display == display_table_header_group ||
                                display == display_table_footer_group || display == display_table_caption ||
                                display == display_table_column || display == display_table_column_group;
        std::vector<std::shared_ptr<render_item>> tops;
        root->for_each_render_item([&](const std::shared_ptr<render_item>& top) {
            // An item a replacement took out, still held, is left alone.
            const render_item* tree = top.get();
            while(tree->parent())
                tree = tree->parent().get();
            if(tree == m_root_render.get())
                tops.push_back(top);
        });
        // A table's rows and row groups are no element's registered items (render_item_table::init inits only the cells
        // and the captions): they are found under the nearest ancestor that has one, the table's.
        if(tops.empty() && table_part)
        {
            for(auto ancestor = root->parent(); ancestor; ancestor = ancestor->parent())
            {
                const auto host = live_item(*ancestor);
                if(!host)
                    continue;
                std::vector<std::shared_ptr<render_item>> pending{host};
                while(!pending.empty())
                {
                    auto item = pending.back();
                    pending.pop_back();
                    if(item->src_el() == root)
                    {
                        tops.push_back(item);
                        continue;
                    }
                    for(const auto& child : item->children())
                        pending.push_back(child);
                }
                break;
            }
        }
        std::vector<render_item_table*>        tables;
        std::unordered_set<const render_item*> reached;
        const auto read = [&](render_item* top) {
            std::vector<render_item*> pending{top};
            while(!pending.empty())
            {
                render_item* item = pending.back();
                pending.pop_back();
                reached.insert(item);
                item->read_outlines();
                if(anonymous(*item))
                    item->src_el()->compute_styles(false);
                if(auto table = dynamic_cast<render_item_table*>(item))
                    tables.push_back(table);
                for(const auto& child : item->children())
                    pending.push_back(child.get());
            }
        };
        for(const auto& top : tops)
        {
            // A flex item that is no block box sits in an anonymous block made from it.
            if(const auto parent = top->parent(); parent && anonymous(*parent) && parent->src_el()->parent() == root)
            {
                parent->src_el()->compute_styles(false);
                parent->read_outlines();
            }
            read(top.get());
            if(table_part)
            {
                for(auto parent = top->parent(); parent; parent = parent->parent())
                {
                    if(auto table = dynamic_cast<render_item_table*>(parent.get()))
                    {
                        tables.push_back(table);
                        break;
                    }
                }
            }
        }
        // A block inside an inline is split out of it (render_item_block::init, split_inlines): its item, and what is under
        // it, sit beside the inline's items, under none of them. The elements below the root find each such item, once,
        // in a walk as long as the restyle's own.
        std::vector<element*> below;
        for(const auto& child : root->children())
            below.push_back(child.get());
        while(!below.empty())
        {
            element* el = below.back();
            below.pop_back();
            el->for_each_render_item([&](const std::shared_ptr<render_item>& item) {
                if(reached.count(item.get()))
                    return;
                const render_item* tree = item.get();
                while(tree->parent())
                    tree = tree->parent().get();
                if(tree == m_root_render.get())
                    read(item.get());
            });
            for(const auto& child : el->children())
                below.push_back(child.get());
        }
        std::sort(tables.begin(), tables.end());
        tables.erase(std::unique(tables.begin(), tables.end()), tables.end());
        // A row's or a row group's restyle marks none of the table's layout dirty (they are no element's items).
        for(auto* table : tables)
        {
            table->read_grid();
            table->mark_layout_dirty();
        }
        // Every table the restyle lays out again (around its items, or inside them) starts its percentage-padded cells
        // from where a first layout starts them.
        std::vector<render_item_table*> around(tables);
        for(const auto& top : tops)
        {
            for(auto parent = top->parent(); parent; parent = parent->parent())
            {
                if(auto table = dynamic_cast<render_item_table*>(parent.get()))
                    around.push_back(table);
            }
        }
        std::sort(around.begin(), around.end());
        around.erase(std::unique(around.begin(), around.end()), around.end());
        for(auto* table : around)
            table->restart_percent_cells();
    }

    std::shared_ptr<render_item> document::live_item(const element& el) const
    {
        std::shared_ptr<render_item> found;
        bool several = false;
        el.for_each_render_item([&](const std::shared_ptr<render_item>& item) {
            auto parent = item->parent();
            if(parent && parent->src_el().get() == &el)
                return;
            auto top = item;
            while(top->parent())
                top = top->parent();
            if(top != m_root_render || item == found)
                return;
            several = several || found;
            found = item;
        });
        return several ? nullptr : found;
    }

    // Telegram (VENDOR.md edit 74): an element's outer box, the part of its computed style its parent's render structure
    // reads (render_item_block::init, split_inlines and render_item_flex::init read a child's display and float).
    document::outer_box document::outer_box_of(const element& el)
    {
        return outer_box{el.css().get_display(), el.css().get_float(), el.css().get_position()};
    }

    void document::record_boxes(const element::ptr& seed)
    {
        // An element recorded already had its ancestors recorded with it.
        for(element::ptr el = seed; el; el = el->parent())
        {
            m_replacement_steps++;
            if(!m_patch_boxes.emplace(el.get(), outer_box_of(*el)).second)
                break;
        }
    }

    void document::note_replacement(const element::ptr& seed, std::string why)
    {
        m_patch_keep_tree = false;
        if(seed)
            m_patch_seeds.push_back({seed, why});
        note_rebuild(std::move(why));
    }

    // Whether `el` or an ancestor is in `set`; each element's answer is kept in `memo`, so a commit steps through each
    // element once whatever the number of questions.
    bool document::inside_any(const element* el, const std::unordered_set<const element*>& set,
                              std::unordered_map<const element*, bool>& memo) const
    {
        std::vector<const element*> path;
        bool inside = false;
        for(const element* e = el; e;)
        {
            m_replacement_steps++;
            if(set.count(e))
            {
                inside = true;
                break;
            }
            auto known = memo.find(e);
            if(known != memo.end())
            {
                inside = known->second;
                break;
            }
            path.push_back(e);
            e = e->parent().get();
        }
        for(const element* e : path)
            memo[e] = inside;
        return inside;
    }

    // Telegram (VENDOR.md edit 95): whether a split of an inline ancestor reaches what `el` holds. render_item_block::init
    // splits each display:inline child around the first block box (not a float) found below it at any depth
    // (render_item::split_inlines, which steps into every child that has children: an inline-block, a table, a float), so
    // a block box that `el` comes to hold splits that ancestor when no block box lies between them. Each ancestor walked
    // is a step (`steps`).
    static bool under_inline_split(const element& el, uint64_t& steps)
    {
        for(auto at = el.parent(); at; at = at->parent())
        {
            steps++;
            if(at->css().get_display() == display_inline)
                return true;
            if(at->is_block_box() && at->css().get_float() == float_none)
                return false;
        }
        return false;
    }

    // Where the session's seeds are replaced (the boundary rule): from each seed in the document up, the first element
    // whose outer box is what it was and whose render item stands alone (a block-level box, an inline-level box with
    // its own formatting, or a replaced element, but no table part, which its table's grid holds; with one live item,
    // not in an anonymous block made from it, which a flex container makes for an item that is not a block box and
    // which inherits from it). A seed under an element that renders nothing and still does not is dropped, unless the
    // document has had an <svg>, which a <use> or a url(#…) paint can draw from anywhere: then it walks on
    // (commit_patch has dropped each under a display:none ancestor that no id reaches, and a text or a structure change
    // under a display:none element that no id reaches seeds nothing at all: edits 97, 117). The root when a walk
    // reaches it or the table-cell cap has cut the document; the outer ones of nested boundaries. Each element a walk
    // passes keeps where it led, so a commit steps through each element once.
    std::vector<element::ptr> document::replacement_boundaries(const std::vector<patch_seed>& seeds,
                                                               const std::unordered_map<const element*, outer_box>& boxes) const
    {
        if(m_table_limited)
            return {m_root};
        std::unordered_map<const element*, const element*> led; // the boundary, or null: dropped
        std::vector<element::ptr> found;
        for(const auto& seed : seeds)
        {
            std::vector<const element*> path;
            const element* verdict = nullptr;
            for(element::ptr b = seed.el; b; b = b->parent())
            {
                m_replacement_steps++;
                auto known = led.find(b.get());
                if(known != led.end())
                {
                    verdict = known->second;
                    break;
                }
                path.push_back(b.get());
                if(b == m_root)
                    return {m_root};
                auto was = boxes.find(b.get());
                if(was == boxes.end() || !(was->second == outer_box_of(*b)))
                    continue;
                const style_display display = b->css().get_display();
                if(display == display_none)
                {
                    if(m_has_svg)
                        continue;
                    break;
                }
                const bool table_part = display == display_table_row || display == display_table_cell ||
                                        display == display_table_caption || display == display_table_column ||
                                        display == display_table_column_group || display == display_table_row_group ||
                                        display == display_table_header_group || display == display_table_footer_group;
                const bool stands_alone = !table_part && (display == display_block || display == display_list_item ||
                                                          display == display_inline_block || display == display_table ||
                                                          display == display_inline_table || display == display_flex ||
                                                          display == display_inline_flex || display == display_grid ||
                                                          display == display_inline_grid || b->is_replaced());
                if(!stands_alone)
                    continue;
                // Edit 95: an inline-level box an inline ancestor's split reaches is made again with that inline when it now
                // holds what splits it (one that held it already was split: several items, no live one); so is a float
                // (edit 116: split_inlines steps into it as into an inline-block).
                if((display == display_inline_block || display == display_inline_table || display == display_inline_flex ||
                    display == display_inline_grid || b->is_float()) &&
                   under_inline_split(*b, m_replacement_steps) && holds_block_box(*b))
                    continue;
                std::shared_ptr<render_item> item = live_item(*b);
                if(!item)
                    continue;
                std::shared_ptr<render_item> parent = item->parent();
                if(parent && parent->src_el() && parent->src_el()->parent() == b)
                    continue;
                verdict = b.get();
                found.push_back(b);
                break;
            }
            for(const element* e : path)
                led[e] = verdict;
        }
        std::unordered_set<const element*> boundaries;
        for(const auto& b : found)
            boundaries.insert(b.get());
        std::unordered_map<const element*, bool> above;
        std::vector<element::ptr> outer;
        for(const auto& b : found)
        {
            auto parent = b->parent();
            if(!parent || !inside_any(parent.get(), boundaries, above))
                outer.push_back(b);
        }
        return outer;
    }

    // Telegram (VENDOR.md edit 74): each boundary's render subtree made again, as a build makes it, and put where the old
    // one was; the render observer hears subtree_replaced for each while the old one is alive. The root among them, or a
    // boundary with no live item under a parent, replaces the root: everything is made again. True when the root was.
    bool document::replace_render_subtrees(const std::vector<element::ptr>& boundaries)
    {
        struct replacement
        {
            element::ptr                 el;
            std::shared_ptr<render_item> old;
            std::shared_ptr<render_item> parent;
            std::shared_ptr<render_item> item;
        };
        std::vector<replacement> made;
        bool root = !m_root_render;
        for(const auto& el : boundaries)
        {
            std::shared_ptr<render_item> old = el == m_root ? nullptr : live_item(*el);
            std::shared_ptr<render_item> parent = old ? old->parent() : nullptr;
            if(!parent)
            {
                root = true;
                break;
            }
            made.push_back({el, old, parent, nullptr});
        }
        if(root)
        {
            replace_root_render();
            return true;
        }
        // The old subtrees go, and the new ones are made as a build makes the tree.
        std::vector<render_item*> tops;
        for(const auto& r : made)
            tops.push_back(r.old.get());
        release_render_subtrees(tops);
        for(auto& r : made)
            r.item = make_render_subtree(r.el, r.parent);
        // Each parent's children once: the old items swapped for the new ones where they were.
        std::unordered_map<const render_item*, const replacement*> by_old;
        std::vector<render_item*> parents;
        for(const auto& r : made)
        {
            by_old.emplace(r.old.get(), &r);
            if(std::find(parents.begin(), parents.end(), r.parent.get()) == parents.end())
                parents.push_back(r.parent.get());
        }
        size_t spliced = 0;
        for(render_item* parent : parents)
        {
            auto& kids = parent->children();
            for(auto at = kids.begin(); at != kids.end();)
            {
                m_replacement_steps++;
                auto r = by_old.find(at->get());
                if(r == by_old.end())
                {
                    ++at;
                    continue;
                }
                spliced++;
                if(r->second->item)
                {
                    *at = r->second->item;
                    r->second->item->parent(r->second->parent);
                    ++at;
                } else
                {
                    at = kids.erase(at);
                }
            }
        }
        if(spliced != made.size())
        {
            replace_root_render();
            return true;
        }
        for(const auto& r : made)
        {
            r.old->parent(nullptr);
            // Line boxes, flex lines and positioned lists can point at the old items until the next layout.
            m_replaced_hold.push_back(r.old);
            if(r.item)
                r.item->mark_layout_dirty();
            else
                r.parent->mark_layout_dirty();
        }
        m_render_tree_serial++;
        m_layout_before_valid = false;
        for(const auto& r : made)
        {
            if(r.item)
                m_pending_replacements.emplace_back(r.old, r.item);
        }
        return false;
    }

    // Telegram (VENDOR.md edits 74, 89): a render subtree's tables give their cells back, and its items leave the layout's
    // lists and their elements.
    void document::release_render_subtrees(const std::vector<render_item*>& tops)
    {
        std::unordered_set<render_item*> gone;
        for(render_item* top : tops)
        {
            std::vector<render_item*> pending{top};
            while(!pending.empty())
            {
                render_item* item = pending.back();
                pending.pop_back();
                m_replacement_steps++;
                gone.insert(item);
                if(auto table = dynamic_cast<render_item_table*>(item))
                    m_table_cells -= table->cells_taken();
                for(const auto& child : item->children())
                    pending.push_back(child.get());
            }
        }
        release_render_items(gone);
    }

    void document::release_render_items(const std::unordered_set<render_item*>& gone)
    {
        const auto in_gone = [&gone](render_item* item) { return gone.count(item) != 0; };
        m_layout_marked.erase(std::remove_if(m_layout_marked.begin(), m_layout_marked.end(), in_gone), m_layout_marked.end());
        m_relayout_roots.erase(std::remove_if(m_relayout_roots.begin(), m_relayout_roots.end(), in_gone), m_relayout_roots.end());
        m_observed.erase(std::remove_if(m_observed.begin(), m_observed.end(), in_gone), m_observed.end());
        for(render_item* item : gone)
            item->src_el()->remove_render(item);
    }

    // Telegram (VENDOR.md edits 74, 89): `el`'s render subtree made under `parent` as a build makes it.
    std::shared_ptr<render_item> document::make_render_subtree(const element::ptr& el, const std::shared_ptr<render_item>& parent)
    {
        m_tabular_elements.clear();
        std::shared_ptr<render_item> item = el->create_render_item(parent);
        fix_tables_layout();
        item = item ? item->init() : nullptr;
        m_tabular_elements.clear();
        return item;
    }

    // Telegram (VENDOR.md edits 89, 95): whether an element is a table part, which outside a table is wrapped with its like
    // siblings in an anonymous table (fix_table_parent), which a link does not make (a block context keeps one whose run
    // is unchanged, edit 112).
    static bool is_table_part(const element& el)
    {
        switch(el.css().get_display())
        {
        case display_table_caption:
        case display_table_cell:
        case display_table_column:
        case display_table_column_group:
        case display_table_footer_group:
        case display_table_header_group:
        case display_table_row:
        case display_table_row_group:
            return true;
        default:
            return false;
        }
    }

    // Telegram (VENDOR.md edit 89): whether `parent`'s render children follow the session's changes to its children by
    // links alone. They do when its one live item is a block formatting context's and the children
    // render_item_block::init would make from its children now are its render children but the fresh block-level ones,
    // those of the removed children and the runs that changed (each a new anonymous block, edit 109) (an inline
    // context's or an inline's: plan_inline_link, edit 95; a flex container's: plan_flex_link, edit 102; one whose
    // formatting context the children flip: plan_flip, edit 106); the first reason that holds otherwise is the refusal.
    // Each child is stepped through once, and each anonymous block's children. A relinked child (edit 92) is a fresh
    // one that was a direct render child (or rendered nothing), its item unlinked as a removed child's; a float or an
    // out-of-flow one links as any other (edits 96, 101), and so does an inline context's or an inline's (edit 116).
    document::link_plan document::plan_link(const element::ptr& parent, const std::unordered_set<const element*>& fresh,
                                            const std::unordered_set<const element*>& relinked) const
    {
        link_plan plan;
        const auto refuse = [&plan](const char* why) {
            plan.refusal = why;
            plan.children.clear();
            plan.unlinked.clear();
            return plan;
        };
        if(m_table_limited)
            return refuse("at the table-cell cap");
        const std::shared_ptr<render_item> item = live_item(*parent);
        if(!item)
        {
            bool any = false;
            parent->for_each_render_item([&any](const std::shared_ptr<render_item>&) { any = true; });
            return refuse(any ? "several render items" : "renders nothing");
        }
        if(parent->is_replaced())
            return refuse("in a replaced element");
        const render_item&    object = *item;
        const std::type_info& type   = typeid(object);
        // A closed <details> renders its first <summary> alone (create_render_item), whatever item class it has.
        if(parent->tag() == _details_ && !parent->get_attr("open"))
            return refuse("in a closed details");
        // Edit 106: an inline context with a block-level child now becomes a block formatting context.
        if(type == typeid(render_item_inline_context))
        {
            for(const auto& child : parent->children())
            {
                m_replacement_steps++;
                if(!std::dynamic_pointer_cast<el_comment>(child) && child->css().get_display() != display_none &&
                   !child->is_float() && child->is_block_box())
                    return plan_flip(parent, item, true, fresh, relinked);
            }
        }
        if(type == typeid(render_item_inline_context) || type == typeid(render_item_inline))
            return plan_inline_link(parent, item, type == typeid(render_item_inline), fresh, relinked);
        if(type == typeid(render_item_flex))
            return plan_flex_link(parent, item, fresh, relinked); // edit 102
        if(type == typeid(render_item_grid))
            return refuse("in a grid");
        if(type == typeid(render_item_table) || type == typeid(render_item_table_row) || type == typeid(render_item_table_part))
            return refuse("in a table");
        if(type != typeid(render_item_block_context))
            return refuse("elsewhere");
        // What render_item_block::init makes of the children in a block formatting context: each child that is not inline
        // alone, and each run of inline children an anonymous block when it holds more than white space (a run of white
        // space alone is dropped). A child create_render_item makes nothing for (a comment, display: none but on an image,
        // a canvas or an svg, which make an item whatever their display: el_image, el_svg) makes nothing.
        // A table part outside a table is wrapped with its like siblings, and the table-skip items beside and between
        // them (white space, a display:none image, canvas or svg), in an anonymous table (fix_table_parent), which is
        // kept while the run it wraps is unchanged (edit 112) and refuses otherwise.
        const auto table_part = [](const element& el) { return is_table_part(el); };
        struct token
        {
            element::ptr                 block;
            std::vector<const element*>  run;
            std::shared_ptr<render_item> table; // edit 112: a kept anonymous table
        };
        // Edit 112: each anonymous table among the render children, with the elements it covers in order: a walk down
        // through the items made from no child of the parent (its anonymous row groups and rows) to each item made from
        // one (a row, a cell, a row group, a table-skip item). One holding anything else refuses. Read once the
        // children reach a table part or a table-skip item, which a run starts with, so a parent holding neither pays
        // nothing.
        struct anonymous_table
        {
            std::shared_ptr<render_item> item;
            std::vector<const element*>  covered;
            bool                         placed = false;
        };
        std::vector<anonymous_table>                   tables;
        std::unordered_map<const element*, size_t>     covered_by;
        std::unordered_map<const render_item*, size_t> table_of;
        bool                                           tables_read = false;
        const auto read_tables = [&]() {
            tables_read = true;
            std::unordered_set<const element*> own_kids;
            std::function<bool(const std::shared_ptr<render_item>&, std::vector<const element*>&)> cover =
                [&](const std::shared_ptr<render_item>& at, std::vector<const element*>& covered) {
                    for(const auto& inner : at->children())
                    {
                        m_replacement_steps++;
                        const element* el = inner->src_el().get();
                        if(own_kids.count(el))
                            covered.push_back(el);
                        else if(el->parent() != parent || !cover(inner, covered))
                            return false;
                    }
                    return true;
                };
            for(const auto& child : item->children())
            {
                m_replacement_steps++;
                const auto tag = std::dynamic_pointer_cast<html_tag>(child->src_el());
                if(!tag || !tag->anonymous_box() || tag->parent() != parent || !dynamic_cast<render_item_table*>(child.get()))
                    continue;
                if(own_kids.empty())
                {
                    for(const auto& kid : parent->children())
                    {
                        m_replacement_steps++;
                        own_kids.insert(kid.get());
                    }
                }
                anonymous_table t{child, {}};
                if(!cover(child, t.covered) || t.covered.empty())
                    return false;
                for(const element* covered : t.covered)
                    covered_by[covered] = tables.size();
                table_of[child.get()] = tables.size();
                tables.push_back(std::move(t));
            }
            return true;
        };
        // The anonymous table whose run is being read (`next` its next covered element), and the rendering child before.
        anonymous_table* reading  = nullptr;
        size_t           next     = 0;
        const element*   previous = nullptr;
        std::vector<token>                 expected;
        std::vector<const element*>        run;
        bool                               solid       = false;
        bool                               block_level = false;
        std::unordered_set<const element*> kids;
        const auto close = [&] {
            if(solid)
                expected.push_back({nullptr, run});
            run.clear();
            solid = false;
        };
        for(const auto& child : parent->children())
        {
            m_replacement_steps++;
            kids.insert(child.get());
            if(std::dynamic_pointer_cast<el_comment>(child) ||
               (child->css().get_display() == display_none && !std::dynamic_pointer_cast<el_image>(child) &&
                !std::dynamic_pointer_cast<el_svg>(child)))
                continue;
            // Edit 112: a kept anonymous table's run, in order and unchanged (none of it fresh, relinked or moved), with
            // neither a table part nor a table-skip item beside it, which a build would have wrapped with it.
            const bool changed = fresh.count(child.get()) || relinked.count(child.get()) || m_patch_moved.count(child.get());
            const bool joins   = table_part(*child) || child->is_table_skip();
            if(joins && !tables_read && !read_tables())
                return refuse("a table part outside a table");
            if(reading)
            {
                if(child.get() != reading->covered[next] || changed)
                    return refuse("a table part outside a table");
                previous = child.get();
                if(++next == reading->covered.size())
                    reading = nullptr;
                continue;
            }
            if(auto at = covered_by.find(child.get()); at != covered_by.end())
            {
                anonymous_table& t = tables[at->second];
                if(t.placed || child.get() != t.covered.front() || changed ||
                   (previous && (table_part(*previous) || previous->is_table_skip())))
                    return refuse("a table part outside a table");
                close();
                t.placed = true;
                expected.push_back({nullptr, {}, t.item});
                block_level = true;
                previous    = child.get();
                next        = 1;
                if(next < t.covered.size())
                    reading = &t;
                continue;
            }
            if(previous && covered_by.count(previous) && joins)
                return refuse("a table part outside a table");
            previous = child.get();
            if(table_part(*child))
                return refuse("a table part outside a table");
            // Edits 92, 109: a relinked or fresh inline child joins its run, made in the run's new anonymous block; one
            // holding a block box would be split around it (split_inlines).
            if(child->is_inline() && (relinked.count(child.get()) || fresh.count(child.get())) &&
               child->css().get_display() == display_inline && holds_block_box(*child))
                return refuse("an inline holding blocks");
            if(!child->is_float() && child->is_block_box())
                block_level = true;
            if(!child->is_inline())
            {
                close();
                expected.push_back({child, {}});
                continue;
            }
            run.push_back(child.get());
            solid = solid || !child->is_white_space();
        }
        close();
        if(reading)
            return refuse("a table part outside a table"); // edit 112: a run cut short
        if(!block_level)
            return plan_flip(parent, item, false, fresh, relinked); // edit 106
        // The render children: a child's own item, an anonymous block (made from the parent: its element is the parent's
        // but none of its children), or a removed child's item (its element left the document's tree). Anything else is a
        // block an inline holding it was split around (render_item::split_inlines).
        std::vector<std::shared_ptr<render_item>> current;
        std::unordered_set<const element*>        found;
        for(const auto& child : item->children())
        {
            m_replacement_steps++;
            const element* el = child->src_el().get();
            if(relinked.count(el))
            {
                found.insert(el);
                plan.unlinked.push_back(child);
                continue;
            }
            // Edit 112: an anonymous table is placed by its run's token; one whose run no longer renders refuses.
            if(!kids.count(el) && el->parent() == parent && dynamic_cast<render_item_table*>(child.get()))
            {
                const auto at = table_of.find(child.get());
                if(at == table_of.end() || !tables[at->second].placed)
                    return refuse("a table part outside a table");
                continue;
            }
            if(kids.count(el) || (el->parent() == parent))
                current.push_back(child);
            else if(!el->parent())
            {
                if(table_part(*el))
                    return refuse("a table part outside a table");
                plan.unlinked.push_back(child);
            }
            else
                return refuse("an inline holding blocks");
        }
        // A relinked child rendered where its item was not a render child of the parent's: in one of its anonymous
        // blocks it goes with that block (edit 109: its run is made again); split around a block, or elsewhere, it is
        // not taken (`a restyled inline`: the inline split again is not followed).
        for(const element* el : relinked)
        {
            if(found.count(el))
                continue;
            int  rendered = 0;
            bool in_run   = false;
            el->for_each_render_item([&](const std::shared_ptr<render_item>& at) {
                auto top = at;
                while(top->parent())
                {
                    m_replacement_steps++;
                    top = top->parent();
                }
                if(top != m_root_render)
                    return;
                rendered++;
                const auto up = at->parent();
                in_run = up && up->parent() == item && !kids.count(up->src_el().get()) && up->src_el()->parent() == parent;
            });
            if(rendered > 1 || (rendered == 1 && !in_run))
                return refuse("a restyled inline");
        }
        // Edits 96, 101: a fresh, removed or relinked float or out-of-flow child links as any other: the render after
        // the link refetches the positioned lists (fetch_positioned, the tree's serial moved), which marks every
        // ancestor of an absolutely or fixed positioned box out of flow (m_out_of_flow), so no relayout boundary or
        // layout cache skips it and the flow pass lays it out at its static position; a float's formatting context root
        // is at or below the relayout boundary the link's marks climb to. A relink is an unlink and a fresh make of the
        // same element.
        const auto made = [&](const element* el) { return fresh.count(el) || relinked.count(el); };
        // Edit 109: the kept children's items and the anonymous blocks, each kept piece's item in its block (one each: a
        // piece split around a block has several).
        std::unordered_map<const element*, std::shared_ptr<render_item>> blocks;
        std::vector<std::shared_ptr<render_item>>                         anonymous;
        std::unordered_map<const element*, std::pair<std::shared_ptr<render_item>, size_t>> pieces;
        for(const auto& child : current)
        {
            const element* el = child->src_el().get();
            if(kids.count(el))
            {
                if(!blocks.emplace(el, child).second)
                    return refuse("an inline holding blocks");
                continue;
            }
            anonymous.push_back(child);
            for(const auto& inner : child->children())
            {
                m_replacement_steps++;
                const element* piece = inner->src_el().get();
                if(kids.count(piece))
                {
                    if(!pieces.emplace(piece, std::make_pair(inner, anonymous.size() - 1)).second)
                        return refuse("an inline holding blocks");
                } else if(piece->parent())
                    return refuse("an inline holding blocks");
            }
        }
        std::unordered_map<const element*, element::ptr> own;
        for(const auto& child : parent->children())
            own.emplace(child.get(), child);
        // The children in order: a block its kept item, or made; a run the anonymous block holding exactly its pieces when
        // none is made, or else a new one holding its kept pieces' items as they are and items made for the others (a
        // fresh or relinked piece, or a white-space piece a run of white space alone left without one). An anonymous
        // block no run keeps whole is unlinked, its pieces no run keeps going with it.
        std::vector<bool> whole(anonymous.size(), false);
        size_t            kept_blocks = 0;
        for(const token& t : expected)
        {
            if(t.table)
            {
                plan.children.push_back({nullptr, t.table});
                continue;
            }
            if(t.block)
            {
                if(made(t.block.get()))
                {
                    plan.children.push_back({t.block, nullptr});
                    continue;
                }
                auto it = blocks.find(t.block.get());
                if(it == blocks.end())
                    return refuse("inline content");
                kept_blocks++;
                plan.children.push_back({nullptr, it->second});
                continue;
            }
            bool                  any_made = false, one_home = true;
            std::optional<size_t> home;
            for(const element* piece : t.run)
            {
                auto p = pieces.find(piece);
                if(made(piece) || p == pieces.end())
                {
                    any_made = true;
                    continue;
                }
                if(!home)
                    home = p->second.second;
                one_home = one_home && *home == p->second.second;
            }
            if(!any_made && home && one_home && !whole[*home] && anonymous[*home]->children().size() == t.run.size())
            {
                auto member = t.run.begin();
                bool same   = true;
                for(const auto& inner : anonymous[*home]->children())
                    same = same && inner->src_el().get() == *member++;
                if(same)
                {
                    whole[*home] = true;
                    plan.children.push_back({nullptr, anonymous[*home]});
                    continue;
                }
            }
            std::vector<child_link> members;
            for(const element* piece : t.run)
            {
                auto p = pieces.find(piece);
                if(!made(piece) && p != pieces.end())
                    members.push_back({nullptr, p->second.first});
                else if(made(piece) || piece->is_white_space())
                    members.push_back({own.at(piece), nullptr});
                else
                    return refuse("inline content");
            }
            plan.children.push_back({nullptr, nullptr, false, members});
        }
        if(kept_blocks != blocks.size())
            return refuse("inline content");
        for(size_t i = 0; i < anonymous.size(); i++)
        {
            if(!whole[i])
                plan.unlinked.push_back(anonymous[i]);
        }
        return plan;
    }

    // Telegram (VENDOR.md edits 106, 116): the new item's children as render_item_block::init makes them from the
    // children now (`to_block`: each run of inline children holding more than white space an anonymous inline context,
    // each other child alone; else every child's item in order), out of the current items: a kept child's item as it is
    // (one of the item's children, or of a block context's anonymous blocks), a fresh or relinked child's to make (an
    // inline one included, edit 116: its old item, wherever the current items held it, goes), and a white-space piece's
    // that a block context dropped; the items of the removed children, the relinked ones and a run a block context
    // drops unlinked. Refused: an inline child holding a block box (init splits it), an element with several items (a
    // relinked inline split around a block among them), a table part, a block box a split would reach
    // (under_inline_split), an item the plan does not account for. Each child and each current item is stepped through
    // once.
    document::link_plan document::plan_flip(const element::ptr& parent, const std::shared_ptr<render_item>& item,
                                            bool to_block, const std::unordered_set<const element*>& fresh,
                                            const std::unordered_set<const element*>& relinked) const
    {
        link_plan plan;
        const auto refuse = [&plan](const char* why) {
            plan.refusal = why;
            plan.flip    = false;
            plan.children.clear();
            plan.unlinked.clear();
            return plan;
        };
        if(parent == m_root || item->src_el() != parent)
            return refuse("the formatting context flips");
        // A block box under an inline-block a <span> holds splits the <span> (split_inlines reaches it, edit 95).
        if(to_block && under_inline_split(*parent, m_replacement_steps))
            return refuse("an inline holding blocks");
        std::unordered_set<const element*> kids;
        for(const auto& child : parent->children())
            kids.insert(child.get());
        // The kept children's items; a removed child's item (its element left the tree) is unlinked.
        std::unordered_map<const element*, std::shared_ptr<render_item>> current;
        const auto take = [&](const std::shared_ptr<render_item>& child) {
            const element* el = child->src_el().get();
            if(kids.count(el))
                return current.emplace(el, child).second;
            if(el->parent())
                return false;
            plan.unlinked.push_back(child);
            return true;
        };
        for(const auto& child : item->children())
        {
            m_replacement_steps++;
            const element* el = child->src_el().get();
            // A block context's anonymous block, made from the parent: its run's items.
            if(!to_block && !kids.count(el) && el->parent() == parent &&
               std::dynamic_pointer_cast<render_item_inline_context>(child))
            {
                for(const auto& inner : child->children())
                {
                    m_replacement_steps++;
                    if(!take(inner))
                        return refuse("an inline holding blocks");
                }
                continue;
            }
            if(!take(child))
                return refuse(kids.count(el) ? "an inline holding blocks" : "elsewhere");
        }
        std::unordered_set<const element*> used;
        std::vector<child_link>            run;
        bool                               solid       = false;
        bool                               block_level = false;
        const auto close = [&] {
            if(solid)
                plan.children.push_back({nullptr, nullptr, false, run});
            else
            {
                for(const auto& member : run)
                {
                    if(member.item)
                        plan.unlinked.push_back(member.item);
                }
            }
            run.clear();
            solid = false;
        };
        for(const auto& child : parent->children())
        {
            m_replacement_steps++;
            const element* el   = child.get();
            auto           was  = current.find(el);
            const bool     made = fresh.count(el) || relinked.count(el);
            if(made && was != current.end())
            {
                plan.unlinked.push_back(was->second);
                current.erase(was);
                was = current.end();
            }
            if(std::dynamic_pointer_cast<el_comment>(child) ||
               (child->css().get_display() == display_none && !std::dynamic_pointer_cast<el_image>(child) &&
                !std::dynamic_pointer_cast<el_svg>(child)))
                continue;
            if(is_table_part(*child))
                return refuse("a table part outside a table");
            const bool kept = !made && was != current.end();
            if(child->is_inline())
            {
                if(child->css().get_display() == display_inline && holds_block_box(*child))
                    return refuse("an inline holding blocks");
                // A piece a block context dropped with its run (white space alone) has no item: made.
                if(!kept && !made && (to_block || !child->is_white_space()))
                    return refuse("elsewhere");
                const child_link link = kept ? child_link{nullptr, was->second} : child_link{child, nullptr};
                if(kept)
                    used.insert(el);
                if(to_block)
                {
                    run.push_back(link);
                    solid = solid || !child->is_white_space();
                } else
                    plan.children.push_back(link);
                continue;
            }
            if(!child->is_float() && child->is_block_box())
                block_level = true;
            if(!kept && !made)
                return refuse("elsewhere");
            if(to_block)
                close();
            if(kept)
                used.insert(el);
            plan.children.push_back(kept ? child_link{nullptr, was->second} : child_link{child, nullptr});
        }
        if(to_block)
            close();
        if(block_level != to_block || used.size() != current.size())
            return refuse("elsewhere");
        plan.flip = true;
        return plan;
    }

    void document::flip_render_item(const element::ptr& parent, const link_plan& plan,
                                    const std::unordered_set<const element*>& fresh,
                                    const std::unordered_set<const element*>& relinked,
                                    std::vector<element::ptr>& renumbered, std::vector<element::ptr>& linked)
    {
        const std::shared_ptr<render_item> old      = live_item(*parent);
        const bool                         to_block = std::dynamic_pointer_cast<render_item_inline_context>(old) != nullptr;
        std::shared_ptr<render_item>       made;
        if(to_block)
            made = std::make_shared<render_item_block_context>(parent);
        else
            made = std::make_shared<render_item_inline_context>(parent);
        made->parent(old->parent());
        // What the new item drops goes as an unlinked child's subtree (link_render_children); the old item and a block
        // context's anonymous blocks leave their elements and the layout's lists, their kept children staying.
        std::vector<render_item*> tops;
        for(const auto& gone : plan.unlinked)
        {
            tops.push_back(gone.get());
            m_replaced_hold.push_back(gone);
        }
        release_render_subtrees(tops);
        std::unordered_set<const element*> kids;
        for(const auto& child : parent->children())
            kids.insert(child.get());
        std::unordered_set<render_item*> shallow{old.get()};
        for(const auto& child : old->children())
        {
            m_replacement_steps++;
            if(!kids.count(child->src_el().get()) && child->src_el()->parent() == parent)
                shallow.insert(child.get());
        }
        release_render_items(shallow);
        const auto make = [&](const element::ptr& el, const std::shared_ptr<render_item>& under) {
            std::shared_ptr<render_item> it = make_render_subtree(el, under);
            if(it)
                it->mark_layout_dirty();
            return it;
        };
        std::list<std::shared_ptr<render_item>> children;
        std::unordered_set<const render_item*>  kept;
        for(const auto& child : plan.children)
        {
            m_replacement_steps++;
            if(!child.run.empty())
            {
                // As render_item_block::init makes a run's anonymous block, inited into an inline context.
                auto anon_el = std::make_shared<html_tag>(parent);
                auto anon    = std::make_shared<render_item_inline_context>(anon_el);
                anon->parent(made);
                std::list<std::shared_ptr<render_item>> inner;
                for(const auto& member : child.run)
                {
                    std::shared_ptr<render_item> it = member.fresh ? make(member.fresh, anon) : member.item;
                    if(!it)
                        continue;
                    if(!member.fresh)
                        kept.insert(it.get());
                    it->parent(anon);
                    inner.push_back(it);
                }
                anon->children() = std::move(inner);
                anon_el->add_render(anon);
                children.push_back(anon);
                continue;
            }
            std::shared_ptr<render_item> it = child.fresh ? make(child.fresh, made) : child.item;
            if(!it)
                continue;
            if(!child.fresh)
                kept.insert(it.get());
            it->parent(made);
            children.push_back(it);
        }
        made->children() = std::move(children);
        // The old item holds only what goes (its anonymous blocks, each with what of its run goes, and the unlinked
        // items): the observer's report names the old subtree as gone, and a kept item is the new item's alone
        // (LayerMirror keeps the nodes of an item no report names old).
        std::list<std::shared_ptr<render_item>> going;
        for(const auto& child : old->children())
        {
            m_replacement_steps++;
            if(kept.count(child.get()))
                continue;
            if(shallow.count(child.get()))
            {
                std::list<std::shared_ptr<render_item>> rest;
                for(const auto& inner : child->children())
                {
                    if(!kept.count(inner.get()))
                        rest.push_back(inner);
                }
                child->children() = std::move(rest);
            }
            going.push_back(child);
        }
        old->children() = std::move(going);
        // In the old item's place: its parent's children, its element's renders, and the grid of a table it is a cell or
        // the caption of (render_item_table's grid holds both).
        if(const auto up = old->parent())
        {
            for(auto& child : up->children())
            {
                if(child == old)
                {
                    child = made;
                    break;
                }
            }
        }
        parent->add_render(made);
        made->mark_layout_dirty();
        if(parent->css().get_display() == display_table_cell || parent->css().get_display() == display_table_caption)
        {
            for(auto up = made->parent(); up; up = up->parent())
            {
                m_replacement_steps++;
                if(std::dynamic_pointer_cast<render_item_table>(up))
                {
                    if(std::find(m_pending_regrids.begin(), m_pending_regrids.end(), up) == m_pending_regrids.end())
                        m_pending_regrids.push_back(up);
                    break;
                }
            }
        }
        number_list_items(parent, fresh, relinked, renumbered);
        // Told once the commit ends (report_replacements), the old item held to then.
        m_replaced_hold.push_back(old);
        m_pending_replacements.emplace_back(old, made);
        linked.push_back(parent);
        m_render_tree_serial++;
        m_layout_before_valid = false;
    }

    // Telegram (VENDOR.md edit 95): whether fix_tables_layout wraps `part` up to an anonymous `display: table`, a block box:
    // a cell whose parent is not a row, a row group, a table or an inline-table; a row whose parent is not a row group, a
    // table or an inline-table; a row group, header or footer whose parent is not a table or an inline-table (each wrap
    // checks its parent's display exactly, fix_table_parent). A caption or a column is not wrapped.
    static bool wrapped_in_a_table(const element& part)
    {
        const element* up = part.parent().get();
        const style_display around = up ? up->css().get_display() : display_none;
        const bool in_table = around == display_table || around == display_inline_table;
        switch(part.css().get_display())
        {
        case display_table_cell:
            return !(in_table || around == display_table_row || around == display_table_row_group);
        case display_table_row:
            return !(in_table || around == display_table_row_group);
        case display_table_row_group:
        case display_table_header_group:
        case display_table_footer_group:
            return !in_table;
        default:
            return false;
        }
    }

    // Telegram (VENDOR.md edit 95): what split_inlines splits an inline around, below `el`: a block box that is not a float,
    // at any depth (it steps into every child that has children), or a table part fix_tables_layout wraps in an anonymous
    // table (wrapped_in_a_table). What makes no item (a comment, display: none but an image or an svg) holds nothing. Each
    // element below `el` is stepped through once; while commit_patch plans (edit 116, `m_block_box_memo_on`) each answer
    // is kept for the commit, so a chain of nested link parents steps through each element once in all.
    bool document::holds_block_box(const element& el) const
    {
        const auto skipped = [](const element& at) {
            return dynamic_cast<const el_comment*>(&at) ||
                   (at.css().get_display() == display_none && !dynamic_cast<const el_image*>(&at) &&
                    !dynamic_cast<const el_svg*>(&at));
        };
        if(m_block_box_memo_on)
        {
            if(auto known = m_block_box_memo.find(&el); known != m_block_box_memo.end())
                return known->second;
            // Depth first: an element's answer is kept once its children are all stepped through, or once one of them is
            // or holds a block box, which every element on the path above it holds too.
            struct frame
            {
                const element*                                   at;
                std::list<std::shared_ptr<element>>::const_iterator next;
            };
            std::vector<frame> path{{&el, el.children().begin()}};
            bool               found = false;
            while(!path.empty())
            {
                frame& top = path.back();
                if(found || top.next == top.at->children().end())
                {
                    m_block_box_memo[top.at] = found;
                    path.pop_back();
                    continue;
                }
                const element& child = **top.next++;
                m_replacement_steps++;
                if(skipped(child))
                    continue;
                if((child.is_block_box() && child.css().get_float() == float_none) || wrapped_in_a_table(child))
                {
                    found = true;
                    continue;
                }
                if(auto known = m_block_box_memo.find(&child); known != m_block_box_memo.end())
                {
                    found = known->second;
                    continue;
                }
                path.push_back({&child, child.children().begin()});
            }
            return m_block_box_memo[&el];
        }
        std::vector<const element*> pending;
        for(const auto& child : el.children())
            pending.push_back(child.get());
        while(!pending.empty())
        {
            m_replacement_steps++;
            const element* at = pending.back();
            pending.pop_back();
            if(skipped(*at))
                continue;
            if(at->is_block_box() && at->css().get_float() == float_none)
                return true;
            if(wrapped_in_a_table(*at))
                return true;
            for(const auto& child : at->children())
                pending.push_back(child.get());
        }
        return false;
    }

    // Telegram (VENDOR.md edit 116): render_item_block::init splits a display:inline child around the first non-float block
    // box split_inlines finds among its items before they are inited, stepping into every item that has children (an
    // inline-block, an inline-flex's items, which flex blockifies, a float, a table's rows and cells), so a child made
    // where such a split reaches splits that inline when it is or holds one.
    bool document::splits_an_inline(const element& el) const
    {
        if(dynamic_cast<const el_comment*>(&el) ||
           (el.css().get_display() == display_none && !dynamic_cast<const el_image*>(&el) && !dynamic_cast<const el_svg*>(&el)))
            return false;
        return (el.is_block_box() && el.css().get_float() == float_none) || wrapped_in_a_table(el) || holds_block_box(el);
    }

    bool document::split_reaches(const element& parent) const
    {
        if(parent.is_block_box() && parent.css().get_float() == float_none)
            return false;
        return under_inline_split(parent, m_replacement_steps);
    }

    // Telegram (VENDOR.md edits 97, 117): the names the svg painter draws or reads (el_svg.cpp: the containers, an <a>
    // among them, which it draws as a group, its SVG-named children with it; the shapes, a <text> and its <tspan>s with
    // their text, a <use>'s target, a paint server and its stops), and a few more it may (an <image>, a
    // <foreignObject>, a mask or a clip path): whatever bears one can be drawn by a <use> or a url(#…) from anywhere,
    // by id (svg_element_by_id). Another HTML element (a <span>, an <img>) is drawn by neither.
    bool document::svg_named(const element& el)
    {
        static const std::unordered_set<std::string> names = {
            "svg",  "g",    "a",      "symbol", "use",     "switch",   "defs",     "circle",         "ellipse",
            "rect", "line", "path",   "text",   "tspan",   "polyline", "polygon",  "textpath",       "lineargradient",
            "radialgradient", "stop", "mask", "marker", "image", "pattern", "clippath", "foreignobject"};
        const char* tag = el.get_tagName();
        if(!tag || !*tag)
            return false;
        std::string name(tag);
        for(char& c : name)
            c = char(std::tolower(static_cast<unsigned char>(c)));
        return names.count(name) != 0;
    }

    bool document::under_display_none(const element& el)
    {
        for(const element* at = &el; at; at = at->parent().get())
        {
            if(at->css().get_display() == display_none)
                return true;
        }
        return false;
    }

    // Telegram (VENDOR.md edits 97, 117): an element bearing an id, whatever its name: a <use> (svg_element_by_id) and
    // a url(#…) paint (select_one) resolve an id to the first element in tree order bearing it, so one inserted before
    // the element they draw, removed from before it or moved past it changes what they draw, and an SVG-named one is
    // what they draw, with its subtree; SVG-named content without one is drawn by nothing. An element whose id the
    // session set, changed or removed counts too: it may have been the first bearer. In a document that never had an
    // <svg> nothing resolves one (an <svg> the session inserts later is made from the final DOM), and nothing is
    // walked.
    bool document::holds_id_bearer(const element& el) const
    {
        if(!m_has_svg)
            return false;
        std::vector<const element*> pending{&el};
        while(!pending.empty())
        {
            m_replacement_steps++;
            const element* at = pending.back();
            pending.pop_back();
            const char* id = at->get_attr("id");
            if((id && *id) || m_patch_ids_changed.count(at))
                return true;
            for(const auto& child : at->children())
                pending.push_back(child.get());
        }
        return false;
    }

    namespace
    {
        // Whether `el` or an ancestor passes `test`; each element's answer is kept in `memo` (inside_any's walk), each
        // step counted.
        template<class Test>
        bool any_in_chain(const element* el, Test test, std::unordered_map<const element*, bool>& memo, uint64_t& steps)
        {
            std::vector<const element*> path;
            bool                        found = false;
            for(const element* at = el; at; at = at->parent().get())
            {
                steps++;
                if(auto known = memo.find(at); known != memo.end())
                {
                    found = known->second;
                    break;
                }
                path.push_back(at);
                if(test(*at))
                {
                    found = true;
                    break;
                }
            }
            for(const element* at : path)
                memo[at] = found;
            return found;
        }
    }

    // Telegram (VENDOR.md edit 117).
    bool document::drawn_by_id(const element& el)
    {
        const char* id = el.get_attr("id");
        return id && *id && svg_named(el);
    }

    bool document::drawn_by_id_in_chain(const element& el, std::unordered_map<const element*, bool>& memo) const
    {
        return any_in_chain(&el, drawn_by_id, memo, m_replacement_steps);
    }

    // Telegram (VENDOR.md edit 121).
    bool document::in_document(const element& el, std::unordered_map<const element*, bool>& memo) const
    {
        const element* root = m_root.get();
        return any_in_chain(&el, [root](const element& at) { return &at == root; }, memo, m_replacement_steps);
    }

    bool document::hidden_above(const element& el, std::unordered_map<const element*, bool>& memo) const
    {
        const element::ptr parent = el.parent();
        return parent && any_in_chain(
                             parent.get(), [](const element& at) { return at.css().get_display() == display_none; }, memo,
                             m_replacement_steps);
    }

    // Depth first, as holds_block_box's memo: an element's answer is kept once its children are all stepped through, or
    // once one of them is or holds an SVG-named id-bearer, which every element on the path above it holds too.
    bool document::holds_drawn_id(const element& el, std::unordered_map<const element*, bool>& memo) const
    {
        if(auto known = memo.find(&el); known != memo.end())
            return known->second;
        struct frame
        {
            const element*                                   at;
            std::list<std::shared_ptr<element>>::const_iterator next;
        };
        std::vector<frame> path{{&el, el.children().begin()}};
        bool               found = false;
        while(!path.empty())
        {
            frame& top = path.back();
            if(found || top.next == top.at->children().end())
            {
                memo[top.at] = found;
                path.pop_back();
                continue;
            }
            const element& child = **top.next++;
            m_replacement_steps++;
            if(drawn_by_id(child))
            {
                found = true;
                continue;
            }
            if(auto known = memo.find(&child); known != memo.end())
            {
                found = known->second;
                continue;
            }
            path.push_back({&child, child.children().begin()});
        }
        return memo[&el];
    }

    // Telegram (VENDOR.md edits 95, 96, 116): plan_link's plan for a parent whose live item is an inline context or an
    // inline (`in_inline`). render_item_block::init makes an inline context's render children the items its children
    // make, in order, wrapping and dropping nothing (white space and floats included), and element::create_render_item
    // makes an inline's likewise: the plan is each child that makes an item, kept (its item the next render child) or
    // made (fresh, or relinked: restyled to another box, edit 116), and the removed and relinked children's items, a
    // float or a positioned one among them (edit 96). With no anonymous block among them, every live item of a child is
    // one of the render children (a split makes the parent a block formatting context, or gives an inline parent
    // several items), so a relinked child with no item among them rendered nothing. It is refused when the change would
    // split the parent: a block-level child of an inline (split around it, render_item::split_inlines; an inline
    // context's makes it a block formatting context, edit 106's plan_flip), a made child holding what split_inlines
    // splits around (holds_block_box) where an inline's split reaches it (a display:inline child, or any child of a
    // parent such a split reaches, under_inline_split), a table part; and when the render children are not the kept
    // children's items, one each (found by element, in any order: edit 110's reorder). Each child is stepped through
    // once, and each such made child's subtree.
    document::link_plan document::plan_inline_link(const element::ptr& parent, const std::shared_ptr<render_item>& item,
                                                   bool in_inline, const std::unordered_set<const element*>& fresh,
                                                   const std::unordered_set<const element*>& relinked) const
    {
        link_plan plan;
        const auto refuse = [&plan](const char* why) {
            plan.refusal = why;
            plan.children.clear();
            plan.unlinked.clear();
            return plan;
        };
        const auto made = [&](const element* el) { return fresh.count(el) || relinked.count(el); };
        const auto makes_item = [](const element& el) {
            return !dynamic_cast<const el_comment*>(&el) &&
                   (el.css().get_display() != display_none || dynamic_cast<const el_image*>(&el) ||
                    dynamic_cast<const el_svg*>(&el));
        };
        // A made child holding a block box splits the inline it is under: the parent itself, or one a split reaches it
        // through (an inline-block inside a <span>).
        const bool split = in_inline || under_inline_split(*parent, m_replacement_steps);
        std::vector<element::ptr>          expected;
        std::unordered_set<const element*> kids;
        for(const auto& child : parent->children())
        {
            m_replacement_steps++;
            kids.insert(child.get());
            if(!makes_item(*child))
                continue;
            if(is_table_part(*child))
                return refuse("a table part outside a table");
            // An inline context's block-level child is plan_flip's (edit 106), which plan_link asks first.
            if(!child->is_float() && child->is_block_box())
                return refuse("an inline holding blocks");
            if(made(child.get()) && (split || child->css().get_display() == display_inline) && holds_block_box(*child))
                return refuse("an inline holding blocks");
            expected.push_back(child);
        }
        // Each kept child's item, by its element (edit 110: a child the session moved is found at its new place); a
        // relinked child's goes as a removed child's (edit 116).
        std::unordered_map<const element*, std::shared_ptr<render_item>> current;
        std::unordered_set<const element*>                                gone;
        for(const auto& child : item->children())
        {
            m_replacement_steps++;
            const element* el = child->src_el().get();
            if(relinked.count(el))
            {
                if(!gone.insert(el).second)
                    return refuse("inline content");
                plan.unlinked.push_back(child);
            } else if(kids.count(el))
            {
                if(!current.emplace(el, child).second)
                    return refuse("inline content");
            } else if(!el->parent())
                plan.unlinked.push_back(child);
            else
                return refuse("inline content");
        }
        size_t taken = 0;
        for(const auto& child : expected)
        {
            if(made(child.get()))
            {
                plan.children.push_back({child, nullptr});
                continue;
            }
            auto at = current.find(child.get());
            if(at == current.end())
                return refuse("inline content");
            plan.children.push_back({nullptr, at->second});
            taken++;
        }
        if(taken != current.size())
            return refuse("inline content");
        return plan;
    }

    // Telegram (VENDOR.md edit 89): the removed children's render subtrees leave the parent's item (alive until the next
    // layout and the report), the fresh block-level ones are made where they go, and the list items after the change are
    // numbered again, as render_item_block::init numbers them (from the parent's `start`, every list item counted). A
    // relinked child (edit 92) goes as a removed one and is made as a fresh one, which numbers itself (init).
    // Telegram (VENDOR.md edit 102): render_item_flex::init's flex items, from the children now: a block box its own
    // item (inited), any other element an anonymous block made from it and holding its item, and a run of text pieces
    // (leading white space skipped, trailing spaces dropped after another piece) an anonymous block made from the
    // container. A kept element's item or wrapper and a kept run's block (the same pieces) must be the render children,
    // one each, found by element and by first piece in any order (edit 110's reorder); fresh and relinked children are
    // made (wrapped as init wraps them), removed and relinked ones' items or wrappers unlinked. A text piece inserted
    // refuses (`text in a flex container`), as does a run that changes (a run gone: `elsewhere`), a table part
    // fix_tables_layout wraps (`a table part outside a table`), a made item where an inline's split reaches the
    // container (`an inline holding blocks`, edit 116), and a render child the plan cannot place.
    document::link_plan document::plan_flex_link(const element::ptr& parent, const std::shared_ptr<render_item>& item,
                                                 const std::unordered_set<const element*>& fresh,
                                                 const std::unordered_set<const element*>& relinked) const
    {
        link_plan  plan;
        const auto refuse = [&plan](const char* why) {
            plan.refusal = why;
            plan.children.clear();
            plan.unlinked.clear();
            return plan;
        };
        struct token
        {
            element::ptr                el; // a child's own item or wrapper; null for a run
            bool                        wrap = false;
            std::vector<const element*> run;
        };
        std::vector<token>          expected;
        std::vector<const element*> run;
        // Trailing spaces go when another piece is no space (init's convert_inlines: a pre run of spaces stays).
        const auto close = [&] {
            if(std::any_of(run.begin(), run.end(), [](const element* piece) { return !piece->is_space(); }))
            {
                while(run.back()->is_space())
                    run.pop_back();
            }
            if(!run.empty())
                expected.push_back({nullptr, false, run});
            run.clear();
        };
        // Edit 116: where an inline's split reaches the container (an inline-flex, or a floated one, under a <span>), a
        // made flex item, blockified, or one holding a block box splits that inline (splits_an_inline).
        const bool split = split_reaches(*parent);
        std::unordered_set<const element*> kids;
        for(const auto& child : parent->children())
        {
            m_replacement_steps++;
            kids.insert(child.get());
            if(std::dynamic_pointer_cast<el_comment>(child) ||
               (child->css().get_display() == display_none && !std::dynamic_pointer_cast<el_image>(child) &&
                !std::dynamic_pointer_cast<el_svg>(child)))
                continue;
            if(split && (fresh.count(child.get()) || relinked.count(child.get())) && splits_an_inline(*child))
                return refuse("an inline holding blocks");
            // fix_tables_layout wraps it in an anonymous table, which init makes a flex item: not followed.
            if(wrapped_in_a_table(*child))
                return refuse("a table part outside a table");
            if(child->css().get_display() == display_inline_text)
            {
                if(fresh.count(child.get()))
                    return refuse("text in a flex container");
                if(!run.empty() || !child->is_white_space())
                    run.push_back(child.get());
                continue;
            }
            close();
            expected.push_back({child, !child->is_block_box(), {}});
        }
        close();
        // Each render child's own element: a wrapper's is the element it wraps (an anonymous html_tag made from it,
        // whose parent it names), a run's none.
        const auto owner = [&parent, &kids](const std::shared_ptr<render_item>& cur) -> const element* {
            const element* src = cur->src_el().get();
            const element* up  = src->parent().get();
            if(up && up != parent.get() && cur->children().size() == 1 && cur->children().front()->src_el().get() == up)
                return up;
            if(up == parent.get() && !kids.count(src))
                return nullptr; // a run's anonymous block
            return src;
        };
        std::vector<std::shared_ptr<render_item>> current;
        for(const auto& cur : item->children())
        {
            m_replacement_steps++;
            // An anonymous table fix_table_parent made around a part the container lost.
            if(!kids.count(cur->src_el().get()) && cur->src_el()->parent() == parent &&
               dynamic_cast<render_item_table*>(cur.get()))
                return refuse("a table part outside a table");
            const element* el = owner(cur);
            if(el && (relinked.count(el) || !el->parent()))
            {
                plan.unlinked.push_back(cur);
                continue;
            }
            current.push_back(cur);
        }
        // Each kept element's item or wrapper by its element, each run's block by its first piece (edit 110: found in
        // any order, so that a child the session moved is found at its new place).
        std::unordered_map<const element*, std::shared_ptr<render_item>> owned, runs;
        for(const auto& cur : current)
        {
            m_replacement_steps++;
            const element* el = owner(cur);
            if(el ? !owned.emplace(el, cur).second
                  : cur->children().empty() || !runs.emplace(cur->children().front()->src_el().get(), cur).second)
                return refuse(el ? "elsewhere" : "text in a flex container");
        }
        size_t taken_owned = 0, taken_runs = 0;
        for(const token& t : expected)
        {
            m_replacement_steps++;
            if(t.el && (fresh.count(t.el.get()) || relinked.count(t.el.get())))
            {
                plan.children.push_back({t.el, nullptr, t.wrap});
                continue;
            }
            std::shared_ptr<render_item> cur;
            if(t.el)
            {
                auto at = owned.find(t.el.get());
                if(at == owned.end() || (at->second->src_el() == t.el) == t.wrap)
                    return refuse("elsewhere");
                cur = at->second;
                taken_owned++;
            } else
            {
                auto at = runs.find(t.run.front());
                if(at == runs.end() || at->second->children().size() != t.run.size())
                    return refuse("text in a flex container");
                cur = at->second;
                size_t i = 0;
                for(const auto& piece : cur->children())
                {
                    if(piece->src_el().get() != t.run[i++])
                        return refuse("text in a flex container");
                }
                taken_runs++;
            }
            plan.children.push_back({nullptr, cur});
        }
        if(taken_owned != owned.size())
            return refuse("elsewhere");
        if(taken_runs != runs.size())
            return refuse("text in a flex container");
        return plan;
    }

    // Telegram (VENDOR.md edit 100): a row group straight in a table whose item is live; its render children (found
    // under the table's item by element) each a row made from one of its element children, an inert item made from one
    // (white space between rows, which fix_table_children leaves where it is), or the item of a row the session removed
    // (put back or not: one put back is made afresh); and every child the session inserted a row, or a table-skip item
    // (white space, a comment, a display:none element: edit 113), which fix_table_children leaves where it is too.
    // Anything else is wrapped in anonymous rows by fix_table_children, which this does not follow. Where an inline's
    // split reaches the table, a made child holding a block box refuses (`an inline holding blocks`, edit 116).
    document::table_link document::plan_table_link(const element::ptr&                       group,
                                                   const std::unordered_set<const element*>& fresh) const
    {
        table_link plan;
        const style_display display = group->css().get_display();
        const bool table_parent = display == display_table || display == display_inline_table; // edit 113
        if(!table_parent && display != display_table_row_group && display != display_table_header_group &&
           display != display_table_footer_group)
            return plan;
        plan.applies       = true;
        const auto refuse = [&plan](const char* why) {
            plan.refusal = why;
            plan.children.clear();
            plan.unlinked.clear();
            return plan;
        };
        if(m_table_limited)
            return refuse("at the table-cell cap");
        // Edit 116: where an inline's split reaches the table (an inline-table under a <span>), a made row, row group or
        // caption holding a block box splits that inline (splits_an_inline).
        const bool split = split_reaches(*group); // a row group's walk stops at a block table
        // Telegram (VENDOR.md edit 113): a table's own children, its row groups and captions (el_table takes no other): its
        // render children each a row group's item or a caption's, made from one of them, or the item of a child the
        // session removed (put back or not: made afresh); and every child the session inserted displayed
        // table-row-group or table-caption. A child displayed otherwise (a -header-group or -footer-group too), which
        // fix_table_children wraps in an anonymous row group, is not followed.
        if(table_parent)
        {
            plan.table = live_item(*group);
            if(!dynamic_cast<render_item_table*>(plan.table.get()))
                return refuse("in a table");
            plan.group_item = plan.table;
            const auto own = [](const element& el) {
                const style_display shown = el.css().get_display();
                return shown == display_table_row_group || shown == display_table_caption;
            };
            std::unordered_set<const element*> kids;
            for(const auto& child : group->children())
            {
                m_replacement_steps++;
                kids.insert(child.get());
            }
            std::unordered_map<const element*, std::shared_ptr<render_item>> items;
            for(const auto& child : plan.table->children())
            {
                m_replacement_steps++;
                const element* el = child->src_el().get();
                if(kids.count(el) && !fresh.count(el))
                    items[el] = child;
                else if(!el->parent() || fresh.count(el))
                    plan.unlinked.push_back(child);
                else
                    return refuse("in a table");
            }
            for(const auto& child : group->children())
            {
                m_replacement_steps++;
                if(fresh.count(child.get()))
                {
                    if(!own(*child) && child->css().get_display() != display_none)
                        return refuse("in a table");
                    if(split && splits_an_inline(*child))
                        return refuse("an inline holding blocks");
                    plan.children.push_back({child, nullptr});
                    continue;
                }
                auto found = items.find(child.get());
                if(found == items.end())
                    continue; // it renders nothing (display: none)
                if(!own(*child))
                    return refuse("in a table");
                plan.children.push_back({nullptr, found->second});
            }
            return plan;
        }
        const element::ptr  table = group->parent();
        const style_display shown = table ? table->css().get_display() : display_none;
        if(shown == display_table || shown == display_inline_table)
            plan.table = live_item(*table);
        if(!dynamic_cast<render_item_table*>(plan.table.get()))
            return refuse("in a table");
        for(const auto& child : plan.table->children())
        {
            m_replacement_steps++;
            if(child->src_el() == group)
            {
                plan.group_item = child;
                break;
            }
        }
        if(!dynamic_cast<render_item_table_part*>(plan.group_item.get()))
            return refuse("in a table");
        // An anonymous row's element names the group its parent though no child of it (fix_table_children).
        std::unordered_set<const element*> kids;
        for(const auto& child : group->children())
            kids.insert(child.get());
        std::unordered_map<const element*, std::shared_ptr<render_item>> items;
        for(const auto& child : plan.group_item->children())
        {
            m_replacement_steps++;
            const element* el = child->src_el().get();
            if(kids.count(el) && !fresh.count(el))
            {
                items[el] = child;
            } else if((!el->parent() || fresh.count(el)) &&
                      (dynamic_cast<render_item_table_row*>(child.get()) || el->is_table_skip())) // edit 113
            {
                plan.unlinked.push_back(child);
            } else
            {
                return refuse("a row group holding what is not a row");
            }
        }
        for(const auto& child : group->children())
        {
            m_replacement_steps++;
            if(fresh.count(child.get()))
            {
                if(child->css().get_display() != display_table_row && !child->is_table_skip()) // edit 113: table-skip
                    return refuse("a row group holding what is not a row");
                if(split && splits_an_inline(*child))
                    return refuse("an inline holding blocks");
                plan.children.push_back({child, nullptr});
                continue;
            }
            auto found = items.find(child.get());
            if(found == items.end())
                continue; // it renders nothing (a comment, display: none)
            if(!dynamic_cast<render_item_table_row*>(found->second.get()) && !child->is_table_skip())
                return refuse("a row group holding what is not a row");
            plan.children.push_back({nullptr, found->second});
        }
        return plan;
    }

    void document::link_table_rows(const table_link& plan, std::vector<element::ptr>& linked)
    {
        std::vector<render_item*> tops;
        for(const auto& gone : plan.unlinked)
            tops.push_back(gone.get());
        release_render_subtrees(tops);
        for(const auto& gone : plan.unlinked)
        {
            gone->parent(nullptr);
            m_replaced_hold.push_back(gone);
            m_pending_unlinks.push_back(gone);
        }
        std::list<std::shared_ptr<render_item>> children;
        std::unordered_set<const render_item*>  fresh_rows;
        for(const auto& child : plan.children)
        {
            m_replacement_steps++;
            if(!child.fresh)
            {
                children.push_back(child.item);
                // Edit 110: a kept row the session moved is placed anew.
                if(m_patch_moved.count(child.item->src_el().get()))
                {
                    m_pending_links.push_back(child.item);
                    linked.push_back(child.item->src_el());
                }
                continue;
            }
            // As a build makes a table's row: its items, then the table fixes (fix_table_parent reads the row's
            // parent), and no init (render_item_table::init inits the cells alone; regrid below).
            m_tabular_elements.clear();
            std::shared_ptr<render_item> made = child.fresh->create_render_item(plan.group_item);
            if(made)
                made->parent(plan.group_item);
            fix_tables_layout();
            m_tabular_elements.clear();
            if(!made)
                continue;
            // Edit 113: under the table, a fresh caption is inited as render_item_table::init inits one, and a fresh row
            // group's rows (its anonymous ones too) are the grid's fresh rows.
            if(plan.group_item == plan.table && made->src_el()->css().get_display() == display_table_caption)
            {
                made = made->init();
                made->parent(plan.group_item);
            } else if(plan.group_item == plan.table)
            {
                for(const auto& row : made->children())
                {
                    m_replacement_steps++;
                    fresh_rows.insert(row.get());
                }
            }
            made->mark_layout_dirty();
            children.push_back(made);
            fresh_rows.insert(made.get());
            m_pending_links.push_back(made);
            linked.push_back(child.fresh);
        }
        plan.group_item->children() = std::move(children);
        plan.group_item->mark_layout_dirty();
        auto table = std::static_pointer_cast<render_item_table>(plan.table);
        m_table_cells -= table->cells_taken();
        table->regrid(fresh_rows);
        m_table_regrids++;
        // A kept cell whose padding is a percentage reads its outlines again, as a first layout does (edit 93).
        table->restart_percent_cells();
        m_render_tree_serial++;
        m_layout_before_valid = false;
    }

    void document::link_render_children(const element::ptr& parent, const link_plan& plan,
                                        const std::unordered_set<const element*>& fresh,
                                        const std::unordered_set<const element*>& relinked,
                                        std::vector<element::ptr>& renumbered, std::vector<element::ptr>& linked)
    {
        const std::shared_ptr<render_item> item = live_item(*parent);
        // Edit 109: an anonymous block the plan drops holds only what goes (its pieces no new run keeps): the observer's
        // report names its subtree as gone, and a kept piece is its new block's alone.
        std::unordered_set<const render_item*> kept;
        for(const auto& child : plan.children)
        {
            if(child.item)
                kept.insert(child.item.get());
            for(const auto& member : child.run)
            {
                if(member.item)
                    kept.insert(member.item.get());
            }
        }
        std::unordered_set<const element*> kids;
        for(const auto& kid : parent->children())
        {
            m_replacement_steps++;
            kids.insert(kid.get());
        }
        for(const auto& gone : plan.unlinked)
        {
            if(gone->src_el()->parent() != parent || kids.count(gone->src_el().get()))
                continue;
            std::list<std::shared_ptr<render_item>> rest;
            for(const auto& inner : gone->children())
            {
                m_replacement_steps++;
                if(!kept.count(inner.get()))
                    rest.push_back(inner);
            }
            gone->children() = std::move(rest);
        }
        std::vector<render_item*> tops;
        for(const auto& gone : plan.unlinked)
            tops.push_back(gone.get());
        release_render_subtrees(tops);
        for(const auto& gone : plan.unlinked)
        {
            gone->parent(nullptr);
            m_replaced_hold.push_back(gone);
            m_pending_unlinks.push_back(gone);
        }
        std::list<std::shared_ptr<render_item>> children;
        bool                                    reordered = false;
        for(const auto& child : plan.children)
        {
            m_replacement_steps++;
            if(!child.run.empty())
            {
                // Edit 109: a run's new anonymous block, as render_item_block::init makes one, inited into an inline context.
                auto anon_el = std::make_shared<html_tag>(parent);
                auto anon    = std::make_shared<render_item_inline_context>(anon_el);
                anon->parent(item);
                std::list<std::shared_ptr<render_item>> inner;
                for(const auto& member : child.run)
                {
                    std::shared_ptr<render_item> it = member.item;
                    if(member.fresh)
                    {
                        it = make_render_subtree(member.fresh, anon);
                        if(it)
                            linked.push_back(member.fresh);
                    }
                    if(!it)
                        continue;
                    it->parent(anon);
                    inner.push_back(it);
                }
                anon->children() = std::move(inner);
                anon_el->add_render(anon);
                anon->mark_layout_dirty();
                children.push_back(anon);
                m_pending_links.push_back(anon);
                continue;
            }
            if(!child.fresh)
            {
                children.push_back(child.item);
                // Edit 110: a kept child the session moved, or an anonymous block holding one, is placed anew.
                if(!m_patch_moved.empty())
                {
                    bool moved = m_patch_moved.count(child.item->src_el().get()) != 0;
                    if(moved)
                        linked.push_back(child.item->src_el());
                    else if(!kids.count(child.item->src_el().get()))
                    {
                        for(const auto& inner : child.item->children())
                        {
                            m_replacement_steps++;
                            if(m_patch_moved.count(inner->src_el().get()))
                            {
                                moved = true;
                                linked.push_back(inner->src_el());
                            }
                        }
                    }
                    if(moved)
                    {
                        m_pending_links.push_back(child.item);
                        reordered = true;
                    }
                }
                continue;
            }
            std::shared_ptr<render_item> made;
            if(child.wrap)
            {
                // Edit 102: as render_item_flex::init wraps an element that is no block box: its item made under the
                // container, inited, and held by an anonymous block made from it, which is inited in turn.
                m_tabular_elements.clear();
                std::shared_ptr<render_item> inner = child.fresh->create_render_item(item);
                fix_tables_layout();
                m_tabular_elements.clear();
                if(inner)
                {
                    auto anon_el = std::make_shared<html_tag>(child.fresh);
                    auto anon_ri = std::make_shared<render_item_block>(anon_el);
                    anon_ri->add_child(inner->init());
                    anon_ri->parent(item);
                    made = anon_ri->init();
                }
            } else
            {
                made = make_render_subtree(child.fresh, item);
            }
            if(!made)
                continue;
            made->parent(item);
            made->mark_layout_dirty();
            children.push_back(made);
            m_pending_links.push_back(made);
            linked.push_back(child.fresh);
        }
        item->children() = std::move(children);
        if(!plan.unlinked.empty() || reordered)
            item->mark_layout_dirty();
        number_list_items(parent, fresh, relinked, renumbered);
        m_render_tree_serial++;
        m_layout_before_valid = false;
    }

    // Telegram (VENDOR.md edits 89, 106): a linked parent's kept list items numbered again, as render_item_block::init
    // numbers a fresh one (which its init numbers), each one whose number changed marked and told.
    void document::number_list_items(const element::ptr& parent, const std::unordered_set<const element*>& fresh,
                                     const std::unordered_set<const element*>& relinked,
                                     std::vector<element::ptr>& renumbered)
    {
        bool lists = false;
        for(const auto& child : parent->children())
            lists = lists || child->css().get_display() == display_list_item;
        if(!lists)
            return;
        int val = atoi(parent->get_attr("start", "1"));
        for(const auto& child : parent->children())
        {
            m_replacement_steps++;
            if(child->css().get_display() != display_list_item)
                continue;
            const std::string index = std::to_string(val++);
            if(child->css().get_list_style_type() < list_style_type_armenian || fresh.count(child.get()) ||
               relinked.count(child.get()))
                continue;
            const char* now = child->get_attr("list_index");
            if(now && index == now)
                continue;
            child->set_attr("list_index", index.c_str());
            if(auto li = live_item(*child))
                li->mark_layout_dirty();
            renumbered.push_back(child);
        }
    }

    // Telegram (VENDOR.md edit 106): the tables whose cells or captions the commit's links flipped make their grids again,
    // once each, after the links (a grid made again per flipped cell would cost the table's cells each time).
    void document::regrid_flipped_tables(bool root_replaced)
    {
        std::vector<std::shared_ptr<render_item>> tables;
        tables.swap(m_pending_regrids);
        if(root_replaced)
            return;
        for(const auto& made : tables)
        {
            auto table = std::static_pointer_cast<render_item_table>(made);
            m_table_cells -= table->cells_taken();
            table->regrid({});
            m_table_regrids++;
            table->restart_percent_cells();
        }
    }

    // Telegram (VENDOR.md edits 74, 89): the replacements, unlinks and links made since the last report, told once each,
    // at the end of what made them; a root replaced among them is told alone, from the root as it was before the first.
    void document::report_replacements()
    {
        std::vector<std::pair<std::shared_ptr<render_item>, std::shared_ptr<render_item>>> pending;
        pending.swap(m_pending_replacements);
        std::vector<std::shared_ptr<render_item>> links, unlinks;
        links.swap(m_pending_links);
        unlinks.swap(m_pending_unlinks);
        if(!m_render_observer)
            return;
        const auto is_root = [](const auto& r) { return !r.second || !r.second->parent(); };
        const auto first_root = std::find_if(pending.begin(), pending.end(), is_root);
        if(first_root != pending.end())
        {
            const auto last_root = std::find_if(pending.rbegin(), pending.rend(), is_root);
            m_render_observer->subtree_replaced(first_root->first.get(), last_root->second);
            return;
        }
        for(const auto& r : pending)
            m_render_observer->subtree_replaced(r.first.get(), r.second);
        for(const auto& gone : unlinks)
            m_render_observer->subtree_unlinked(gone.get());
        for(const auto& made : links)
            m_render_observer->subtree_linked(made);
    }

    void document::replace_root_render()
    {
        std::shared_ptr<render_item> old = m_root_render;
        // The old items leave their elements first: the new ones register as they are made.
        if(old)
        {
            std::vector<render_item*> pending{old.get()};
            while(!pending.empty())
            {
                render_item* item = pending.back();
                pending.pop_back();
                item->src_el()->remove_render(item);
                for(const auto& child : item->children())
                    pending.push_back(child.get());
            }
        }
        m_tabular_elements.clear();
        m_table_cells = 0;
        // Telegram (VENDOR.md edit 84): the cells count from zero in tree order, as a build's; a cap reached already is not
        // reported again.
        const bool table_limited = m_table_limited;
        m_table_limited          = false;
        m_table_quiet            = table_limited;
        m_observed.clear();
        m_root_render = m_root->create_render_item(nullptr);
        m_render_tree_serial++;
        m_layout_marked.clear();
        m_relayout_roots.clear();
        m_layout_before_valid = false;
        fix_tables_layout();
        if(m_root_render)
            m_root_render = m_root_render->init();
        m_table_quiet = false;
        m_tabular_elements.clear();
        if(!m_root_render)
        {
            // A root that goes (`display: none` on the document element) leaves no size, as a fresh document's, and no
            // layout to point at the replaced items (the report holds the old root until it is told).
            m_size.width  = 0;
            m_size.height = 0;
            m_replaced_hold.clear();
        }
        // A root that appears or goes is reported too, its missing side null.
        if(old || m_root_render)
            m_pending_replacements.emplace_back(old, m_root_render);
    }

    int document::selector_scope()
    {
        if(m_selector_scope >= 0)
            return m_selector_scope;
        bool           attributes = false;
        bool           positions  = false;
        bool           backward   = false;
        bool           backward_of = false;
        selector_names names{m_left_classes, m_left_ids, m_left_attrs, m_left_pseudo};
        for(const css* sheet : {&m_master_css, &m_styles, &m_user_css})
        {
            for(const auto& sel : sheet->selectors())
            {
                if(!sel)
                    continue;
#if 0
                scan_selector(*sel, attributes, positions);
#else
                // Telegram (VENDOR.md edit 42): a rule positional in its subject alone is kept apart.
                bool subject = false;
                bool generated = false;
                scan_positions(*sel, attributes, positions, subject, backward, backward_of, true, generated, true);
                m_generated_siblings = m_generated_siblings || generated; // Telegram (VENDOR.md edit 124)
                if(subject)
                {
                    const bool child = sel->m_left && sel->m_combinator == combinator_child;
                    m_subject_positions.push_back({sel->m_right.m_tag, child ? sel->m_left->m_right.m_tag : star_id});
                }
#endif
                collect_ancestor_names(*sel, !(sel->m_style && sel->m_style->declares_custom_property()), names);
                // Telegram (VENDOR.md edit 75)
                std::unordered_set<string_id> pseudo;
                collect_pseudo_classes(*sel, pseudo);
                for(string_id name : pseudo)
                    m_pseudo_class_rules[name].push_back(sel.get());
                // Telegram (VENDOR.md edit 77)
                std::unordered_set<string_id> classes, ids, attrs;
                collect_names(*sel, classes, ids, attrs);
                for(string_id name : classes)
                    m_class_rules[name].push_back(sel.get());
                for(string_id name : ids)
                    m_id_rules[name].push_back(sel.get());
                for(string_id name : attrs)
                    m_attr_rules[name].push_back(sel.get());
            }
        }
        bool counters = mentions_counters(m_master_styles);
        for(const auto& sheet : m_css)
            counters = counters || mentions_counters(sheet.text);
        m_selector_scope = (attributes ? 1 : 0) | (positions ? 2 : 0) | (counters ? 4 : 0);
        m_backward_positions = backward; // Telegram (VENDOR.md edit 90)
        m_backward_of_lists  = backward_of;
        if(!m_subject_positions.empty())
            m_selector_scope |= 16; // Telegram (VENDOR.md edit 42)
        // Telegram (VENDOR.md edit 31.5): 8 when :empty is used: a change of an element's children changes how the
        // element itself matches, which the commit matches again where it flipped (edit 88).
        for(const css* sheet : {&m_master_css, &m_styles, &m_user_css})
        {
            for(const auto& sel : sheet->selectors())
            {
                if(sel && uses_empty(*sel))
                {
                    m_selector_scope |= 8;
                    break;
                }
            }
        }
        return m_selector_scope;
    }

    namespace
    {
        // Telegram (VENDOR.md edit 73): the first attribute, in name order, whose presence or value differs.
        std::string first_changed_key(const string_map& before, const string_map& after)
        {
            std::set<std::string> names;
            for(const auto& entry : before)
                names.insert(entry.first);
            for(const auto& entry : after)
                names.insert(entry.first);
            for(const auto& name : names)
            {
                auto a = before.find(name), b = after.find(name);
                if((a == before.end()) != (b == after.end()) || (a != before.end() && a->second != b->second))
                    return name;
            }
            return std::string();
        }
    }

    bool document::apply_retag(const element::ptr& el, const string_map& attrs, bool check)
    {
        auto             tag          = std::static_pointer_cast<html_tag>(el);
        const string_map attrs_before = tag->attributes();
        tag->reset_attributes(attrs);
        return rematch(el, check, attrs_before);
    }

    namespace
    {
        bool has_pseudo_children(const elements_list& children)
        {
            for(const auto& child : children)
                if(child->tag() == __tag_before_ || child->tag() == __tag_after_)
                    return true;
            return false;
        }
    }

    bool document::rematch(const element::ptr& el, bool check, const string_map& attrs_before_change)
    {
        const rematch_state state = rematch_begin(el, check, attrs_before_change);
        auto                tag   = std::static_pointer_cast<html_tag>(el);
        elements_list children;
        children.swap(tag->m_children);
        const css* sheets[3] = {&m_master_css, &m_styles, &m_user_css};
        {
            // Telegram (VENDOR.md edits 31.5, 122): :empty reads the children set aside, not the empty list matching sees,
            // and so do the positional and sibling predicates for the ::before and ::after the match makes, in the order
            // they are put back in below.
            struct Aside
            {
                html_tag& tag;
                ~Aside() { tag.set_children_for_matching(nullptr); }
            } aside{*tag};
            tag->set_children_for_matching(&children);
            tag->apply_matching(sheets, m_match_epoch);
        }
        elements_list pseudo;
        pseudo.swap(tag->m_children);
        for(const auto& child : pseudo)
        {
            if(child->tag() == __tag_before_)
                children.push_front(child);
            else
                children.push_back(child);
        }
        tag->m_children.swap(children);
        return rematch_finish(state);
    }

    document::rematch_state document::rematch_begin(const element::ptr& el, bool check, const string_map& attrs_before_change)
    {
        auto          tag = std::static_pointer_cast<html_tag>(el);
        rematch_state state;
        // Telegram (VENDOR.md edit 84): the generated content before; what the match makes and drops is compared with it
        // at rematch_finish, not noted as it happens.
        state.generated_before = generated_fingerprint(*el);
        state.text_refusals    = m_text_refusals; // Telegram (VENDOR.md edit 115)
        state.pseudo_refusals  = m_pseudo_refusals;
        m_rematching++;
        state.el      = el;
        state.check   = check;
        state.counted = tag->counted(); // edit 78: read before the match forgets it
        state.reads_var_before = tag->reads_var(); // edit 99: likewise
        // Telegram (VENDOR.md edits 91, 98): the ::before and ::after forget_matched_styles drops below, kept so that a
        // match that keeps the element's tree can put them back (take_back_generated).
        for(const auto& child : el->m_children)
        {
            if(child->tag() != __tag_before_ && child->tag() != __tag_after_)
                continue;
            state.generated_aside.push_back(child);
            if(const auto pseudo = std::dynamic_pointer_cast<html_tag>(child); pseudo && pseudo->reads_var())
                state.generated_reads_var = true;
        }
        state.neutral = check;
        if(state.neutral)
        {
            state.rules_before.reserve(el->m_used_styles.size());
            state.held_before.reserve(el->m_used_styles.size()); // Telegram (VENDOR.md edit 79)
            for(const auto& used : el->m_used_styles)
            {
                state.rules_before.emplace_back(used->m_selector.get(), used->m_used);
                state.held_before.push_back(used->m_selector);
            }
            std::sort(state.rules_before.begin(), state.rules_before.end());
            state.attrs_before = attrs_before_change;
        }
        // Telegram (VENDOR.md edit 17): an element declaring custom properties before or after may change what the var()s
        // below it read (commit_patch matches those again).
        if(tag->declares_custom_properties())
            note_custom_top(el);
        tag->forget_matched_styles();
        return state;
    }

    void document::rematch_pass(const rematch_state& state, int sheet)
    {
        const css* sheets[3] = {&m_master_css, &m_styles, &m_user_css};
        std::static_pointer_cast<html_tag>(state.el)->apply_matching_pass(*sheets[sheet], sheet);
    }

    bool document::rematch_finish(const rematch_state& state)
    {
        // Telegram (VENDOR.md edit 84): generated content the match made again equal changes nothing the cut reads.
        if(m_rematching > 0)
            m_rematching--;
        if(m_generated_watch && generated_fingerprint(*state.el) != state.generated_before)
            m_generated_changed = true;
        // Telegram (VENDOR.md edit 115): a cap that refused something during a match may have cut in the patch's order, the
        // later elements' content alive, where a build would not, though nothing printed or counted changed: the text-piece
        // cap when a ::before or ::after asked for other content than before (a content rule started matching, attr() or
        // counters() grew; one came or went: cut back to its old pieces, or a rule's kept where another's was refused),
        // the pseudo-element cap when, besides, the element's rules changed or its match is unchecked (a refused
        // pseudo-element leaves nothing to compare). As a change, the commit replays the style pass near the cap; content
        // asked for as before, under the same rules, is cut the same.
        const bool text_refused   = m_text_refusals != state.text_refusals;
        const bool pseudo_refused = m_pseudo_refusals != state.pseudo_refusals;
        if(m_generated_watch && (text_refused || pseudo_refused))
        {
            const auto requests = [](const elements_list& list) {
                std::vector<std::pair<string_id, std::string>> out;
                for(const auto& e : list)
                {
                    if(const auto* g = dynamic_cast<const el_before_after_base*>(e.get()))
                        out.emplace_back(e->tag(), g->requested_content());
                }
                std::sort(out.begin(), out.end());
                return out;
            };
            elements_list aside(state.generated_aside.begin(), state.generated_aside.end());
            if(requests(aside) != requests(state.el->m_children) ||
               (pseudo_refused &&
                (!state.check || std::static_pointer_cast<html_tag>(state.el)->used_rules() != state.rules_before)))
                m_generated_changed = true;
        }
        return rematch_settle(state);
    }

    bool document::rematch_settle(const rematch_state& state)
    {
        const element::ptr& el  = state.el;
        auto                tag = std::static_pointer_cast<html_tag>(el);
        const bool          check   = state.check;
        // Telegram (VENDOR.md edit 90): changed until the comparison below says otherwise.
        m_rematch_changed = true;
        m_patch_quiet.erase(el.get());
        auto used_rules = [&el]() {
            std::vector<std::pair<const css_selector*, bool>> rules;
            rules.reserve(el->m_used_styles.size());
            for(const auto& used : el->m_used_styles)
                rules.emplace_back(used->m_selector.get(), used->m_used);
            std::sort(rules.begin(), rules.end());
            return rules;
        };
        const auto&  rules_before = state.rules_before;
        string_map   attrs_before = state.attrs_before;
        // Telegram (VENDOR.md edit 105): or whose inline or animated declarations declared one before.
        const auto declared_before = [&attrs_before]() {
            for(const char* name : {"style", animated_style_attribute})
            {
                auto it = attrs_before.find(name);
                if(it != attrs_before.end() && it->second.find("--") != std::string::npos)
                    return true;
            }
            return false;
        };
        if(tag->declares_custom_properties() || declared_before())
            note_custom_top(el); // edit 17
        // Telegram (VENDOR.md edit 78): a counted element matched again, before or after, changes what the counters count.
        // Edit 118: and its ::before's and ::after's counters are a build's only in that run (litehtml adds to a counter's
        // holder in place, so a match after the build counts again): before it, their prints wait for it (below).
        const bool counted = (state.counted || tag->counted()) && (selector_scope() & 4);
        if(counted)
            m_patch_counters = true;
        // Telegram (VENDOR.md edit 73): why the tree cannot be kept, for rebuild_reason.
        if(!check)
        {
            m_retag_reason = std::string("element: ") + (el->get_tagName() ? el->get_tagName() : "");
            return false;
        }
        // Telegram (VENDOR.md edits 91, 98): an element with a ::before or ::after before or after the match keeps its
        // render tree only when the match keeps it as any element's and the old ones go back, or (edit 114) the changed
        // ones are made again (below).
        const bool generated = !state.generated_aside.empty() || has_pseudo_children(el->m_children);
        const auto refuse    = [&](std::string reason) {
            m_retag_reason = std::move(reason);
            return false;
        };
        attrs_before.erase("class");
        string_map attrs_after = tag->attributes();
        attrs_after.erase("class");
        // Telegram (VENDOR.md edits 103, 107): nothing reads a data attribute but the rules that match on it, compared
        // below, and attr() in generated content, whose print the put-back compares (edit 98); of the host's markers only
        // data-tg-dir is read, by a UA rule. Nor these, which no element type reads by name (an allow-list: lang, which
        // :lang() reads off an ancestor, and dir stay out).
        const auto selector_only = [](const std::string& name) {
            static const std::unordered_set<std::string>& names = *new std::unordered_set<std::string>{
                "hidden", "title", "role", "alt", "datetime", "reversed", "span"};
            return name.compare(0, 5, "data-") == 0 || name.compare(0, 5, "aria-") == 0 || names.count(name) != 0;
        };
        for(string_map* attrs : {&attrs_before, &attrs_after})
        {
            for(auto it = attrs->begin(); it != attrs->end();)
                it = selector_only(it->first) ? attrs->erase(it) : std::next(it);
        }
        // Telegram (VENDOR.md edit 27): an animated element's declarations change on every frame. A change of them keeps
        // the tree when every property it changes is paint-only, as a class change whose rules declare only those does.
        auto take_animated = [](string_map& attrs) {
            auto        it   = attrs.find(animated_style_attribute);
            std::string text = it == attrs.end() ? std::string() : it->second;
            if(it != attrs.end())
                attrs.erase(it);
            return text;
        };
        const std::string animated_before = take_animated(attrs_before);
        const std::string animated_after  = take_animated(attrs_after);
#if 0
        if(attrs_before != attrs_after)
            return false;
        const std::vector<std::string> animated = changed_declarations(animated_before, animated_after);
#else
        // Telegram (VENDOR.md edit 62): a script's inline style changes on every frame too (an rAF loop setting
        // el.style.transform), and keeps the tree on the same terms: its changed properties join the animated ones.
        auto take_style = [](string_map& attrs) {
            auto        it   = attrs.find("style");
            std::string text = it == attrs.end() ? std::string() : it->second;
            if(it != attrs.end())
                attrs.erase(it);
            return text;
        };
        const std::string style_before = take_style(attrs_before);
        const std::string style_after  = take_style(attrs_after);
        // Telegram (VENDOR.md edit 94): an element inside an <svg> has no render item (the svg is one leaf, whose painter
        // reads the DOM below it at draw time): no change of its attributes, rules or properties changes the tree. The
        // svg's own attributes are read by layout (its size), its painter and matching; its properties are checked below.
        bool in_svg = false;
        for(auto p = el->parent(); p && !in_svg; p = p->parent())
            in_svg = dynamic_cast<const el_svg*>(p.get()) != nullptr;
        if(attrs_before != attrs_after && !in_svg && !dynamic_cast<const el_svg*>(el.get()))
            return refuse("attribute: " + first_changed_key(attrs_before, attrs_after)); // edit 73
        std::vector<std::string> animated = changed_declarations(animated_before, animated_after);
        for(auto& property : changed_declarations(style_before, style_after))
            animated.push_back(std::move(property));
#endif
        // A property whose change keeps the tree: paint-only, or one nothing renders (edit 93); or one only layout reads
        // (edit 63; the caller lays the document out again), or a text property (edit 93), on any box; any inside an <svg>
        // (edit 94).
        // Telegram (VENDOR.md edit 105): a custom property is read only through the var()s that name it, which the
        // commit's reach matches again below the element (edit 17) and check_var_readers judges (edit 99), the element's
        // own among them: it keeps the tree here, noted as changed.
        std::set<std::string> customs;
        const auto kept = [in_svg, &customs](const std::string& property) {
            if(property.compare(0, 2, "--") == 0)
            {
                customs.insert(property);
                return true;
            }
            return in_svg || paint_only_property(property) || unrendered_property(property) ||
                   geometry_only_property(property) || text_property(property);
        };
        // Telegram (VENDOR.md edit 114): while the session can still take fresh children (m_generated_window: the
        // session's matches and the commit's own), a ::before or ::after that prints, matches or is declared otherwise is
        // made again, linked as a fresh child of the element, rather than refusing; not inside an <svg>.
        const bool remake_allowed = m_generated_window && !in_svg;
        bool       remake_before = false, remake_after = false;
        // Telegram (VENDOR.md edit 108): the outer box's own properties (outer_box_of's: display, float, position) refused
        // by name are judged by the box they leave, at the commit; any other refuses here.
        const auto outer_box_property = [](const std::string& property) {
            return property == "display" || property == "float" || property == "position";
        };
        std::string box_reason;
        for(const auto& property : animated)
        {
            if(kept(property))
                continue;
            if(box_reason.empty())
                box_reason = "property: " + property;
            if(!outer_box_property(property))
                return refuse(box_reason); // edit 73: the first refused inline property, a box property among them
        }
        const auto                                        rules_after = used_rules();
        std::vector<std::pair<const css_selector*, bool>> changed;
        std::set_symmetric_difference(rules_before.begin(), rules_before.end(), rules_after.begin(), rules_after.end(),
                                      std::back_inserter(changed));
        // Telegram (VENDOR.md edit 73): every changed rule is looked at, so that rebuild_reason names the smallest property
        // that keeps the tree from being kept, whatever order the rules come in (`changed` is sorted by address).
        bool        kept_all = true;
        std::string offending, box_offending;
        for(const auto& rule : changed)
        {
            if(!rule.first->m_style)
            {
                kept_all = kept_all && in_svg;
                continue;
            }
            // Edit 108: a pseudo-element's rule (an element's own, edit 98) sets the ::before's or ::after's box, which
            // the commit's check of the element's box does not see: its box properties refuse here, unless the window is
            // open, where any property a ::before's or ::after's rule declares that no kept set holds makes it again (edit
            // 114).
            bool      pseudo    = false;
            string_id generates = empty_id; // edit 114: the ::before or ::after the rule styles
            for(const auto& part : rule.first->m_right.m_attrs)
            {
                pseudo = pseudo || part.type == select_pseudo_element;
                if(part.type == select_pseudo_element && (part.name == _before_ || part.name == _after_))
                    generates = part.name;
            }
            rule.first->m_style->only_declares([&](string_id name) {
                const std::string& text     = _s(name);
                const std::string  property = text.compare(0, 8, "-lh-raw-") == 0 ? text.substr(8) : text;
                if(!kept(property) && generates != empty_id && remake_allowed)
                {
                    (generates == _before_ ? remake_before : remake_after) = true; // edit 114: made again below
                    return true;
                }
                if(!kept(property))
                {
                    const bool box = outer_box_property(property) && !pseudo; // edit 108
                    kept_all       = kept_all && box;
                    std::string& worst = box ? box_offending : offending;
                    if(worst.empty() || property < worst)
                        worst = property;
                }
                return true;
            });
        }
        // Edit 73: the smallest refused rule property, a box property among them (a deferred inline box property is named
        // only where its box changes, at the commit).
        if(!kept_all)
        {
            const std::string& smallest =
                box_offending.empty() || (!offending.empty() && offending < box_offending) ? offending : box_offending;
            return refuse(smallest.empty() ? std::string("rule") : "rule: " + smallest);
        }
        if(box_reason.empty() && !box_offending.empty())
            box_reason = "rule: " + box_offending;
        // Telegram (VENDOR.md edits 91, 98): the old ::before and ::after go back when they print as the new ones do; the
        // restyle then computes them as the element's other children (a rule of theirs that started or stopped matching
        // is the element's own, checked above).
        // Telegram (VENDOR.md edit 114): otherwise, or when a rule of theirs declared a property no kept set holds, the
        // element keeps its tree as a structure parent: its new ::before and ::after are fresh children its plan links,
        // the old ones (released before the match and out of the tree, edit 91) removed ones whose items it unlinks.
        // Each goes back or is made again alone (take_back_each_generated).
        // Telegram (VENDOR.md edit 118): a counted element's, in a match before the commit's counter run, goes back
        // when it is matched as its old one and of the same shape (its texts aside), whatever it prints: the run
        // matches the element again in a build's order, and its settle compares the print, keeping the old one or
        // making it again. What comes, goes or is forced is decided here as before (edit 90's reach reads the note).
        // Telegram (VENDOR.md edit 120): one that comes or goes makes the element a position parent too.
        bool remade = false;
        if(generated && remake_allowed)
        {
            std::vector<element::ptr> made;
            const size_t put_back =
                take_back_each_generated(state, remake_before, remake_after, made, counted && !m_counters_running);
            if(!made.empty() || put_back != state.generated_aside.size())
            {
                note_structure(el, "restyle", 0);
                m_patch_generated.insert(m_patch_generated.end(), made.begin(), made.end());
                m_patch_generated_owners.push_back(el);
                remade = true;
                // Telegram (VENDOR.md edit 120): litehtml counts a ::before and an ::after among the element's children
                // (is_nth_child, is_nth_last_child), so one that came or went moves the other children's places, which a
                // rule positional in its subject alone reads (edit 42): the element is a position parent. A ::before is
                // its owner's first child and an ::after its last.
                unsigned was = 0, is = 0;
                for(const auto& aside : state.generated_aside)
                    was |= aside->tag() == __tag_before_ ? 1u : 2u;
                if(!el->m_children.empty())
                {
                    is |= el->m_children.front()->tag() == __tag_before_ ? 1u : 0u;
                    is |= el->m_children.back()->tag() == __tag_after_ ? 2u : 0u;
                }
                if(was != is)
                {
                    note_position_parent(el);
                    // Telegram (VENDOR.md edit 123): after the commit styled the inserted subtrees, the fresh ones
                    // below the element were matched with its children's old places (match_moved_fresh).
                    if(m_moved_watch &&
                       std::find(m_patch_moved_owners.begin(), m_patch_moved_owners.end(), el) == m_patch_moved_owners.end())
                        m_patch_moved_owners.push_back(el);
                }
            }
        } else if(generated && !take_back_generated(state))
            return refuse("pseudo-element children");
        // Telegram (VENDOR.md edit 20): whether a rule that started or stopped matching decides paint order or a paint
        // group, which commit_patch tells the render observer; not inside an <svg>, where nothing has an item (edit 94).
        if(m_render_observer && !in_svg)
        {
            for(const auto& rule : changed)
            {
                const bool other = rule.first->m_style->only_declares([](string_id name) {
                    const std::string& text     = _s(name);
                    const std::string  property = text.compare(0, 8, "-lh-raw-") == 0 ? text.substr(8) : text;
                    return !paint_order_property(property);
                });
                if(!other)
                {
                    m_patch_paint_order.insert(el.get());
                    break;
                }
            }
            // Telegram (VENDOR.md edit 27): an animated property that decides paint order, as a rule's.
            if(std::any_of(animated.begin(), animated.end(), paint_order_property))
                m_patch_paint_order.insert(el.get());
        }
        m_rematch_changed = !changed.empty() || !animated.empty() || remade; // Telegram (VENDOR.md edits 90, 114)
        // Telegram (VENDOR.md edit 99): a var() reader kept, which check_var_readers looks at if the session changes what
        // its var()s resolve to (a match forgets that it read var() until the next compute, so var_readers misses it).
        if(state.reads_var_before || state.generated_reads_var)
            m_patch_var_matched.push_back(el);
        m_patch_changed_customs.insert(customs.begin(), customs.end()); // edit 105
        if(!box_reason.empty())
            m_patch_box_checks.push_back({el, box_reason}); // edit 108
        return true;
    }

    // Telegram (VENDOR.md edit 99).
    void document::note_changed_customs(const std::string& before, const std::string& after)
    {
        std::map<std::string, std::string> was, is;
        auto trimmed = [](const std::string& value) {
            const size_t a = value.find_first_not_of(" \t\n");
            return a == std::string::npos ? std::string() : value.substr(a, value.find_last_not_of(" \t\n") - a + 1);
        };
        for(const auto& d : split_style_declarations(before))
            was[d.first] = trimmed(d.second);
        for(const auto& d : split_style_declarations(after))
            is[d.first] = trimmed(d.second);
        for(const auto& [name, value] : is)
        {
            auto it = was.find(name);
            if(name.compare(0, 2, "--") == 0 && (it == was.end() || it->second != value))
                m_patch_changed_customs.insert(name);
        }
        for(const auto& [name, value] : was)
        {
            if(name.compare(0, 2, "--") == 0 && !is.count(name))
                m_patch_changed_customs.insert(name);
        }
    }

    // Telegram (VENDOR.md edits 99, 105): no kept check compares what a var() resolves to (edit 17's subst_vars substitutes
    // it at the next compute). A custom property's value changes without a refusal of its declarer through the root's
    // declarations, through its declarer's own change (edit 105: rematch_settle notes it) and through an environment
    // change under one holding light-dark() or a viewport unit, which is never parsed again (its readers keep their
    // trees, VENDOR.md says why), so each reader the session matched again with its tree kept is judged, for the properties
    // whose var()s name a changed custom property (or one a declarer the session matched chains from one), as a kept
    // restyle of them would be: its matched style's, its inline and animated declarations', and its ::before's and
    // ::after's (whose matched styles a put-back adopted). Not inside an <svg>, where nothing has an item (edit 94).
    void document::check_var_readers()
    {
        std::vector<element::ptr> noted;
        noted.swap(m_patch_var_matched);
        std::set<std::string> changed;
        changed.swap(m_patch_changed_customs);
        if(changed.empty())
            return;
        using uses = std::vector<std::pair<std::string, std::vector<std::string>>>;
        // The inline and animated declarations holding a var(), with the custom properties they name: the function name in
        // any case, as CSS reads it (litehtml substitutes VAR( as var(), style.cpp), the names in theirs.
        auto declared_uses = [](const char* text, uses& out) {
            for(const auto& d : split_style_declarations(text))
            {
                std::vector<std::string> names;
                const std::string lower = lowcase(d.second);
                for(size_t at = lower.find("var("); at != std::string::npos; at = lower.find("var(", at + 4))
                {
                    size_t start = d.second.find_first_not_of(" \t\n", at + 4);
                    size_t end   = start == std::string::npos ? start : d.second.find_first_of(",) \t\n", start);
                    if(start != std::string::npos)
                        names.push_back(d.second.substr(start, end == std::string::npos ? std::string::npos : end - start));
                }
                if(!names.empty())
                    out.emplace_back(d.first, std::move(names));
            }
        };
        std::vector<std::pair<element::ptr, uses>> readers;
        std::unordered_set<const element*> seen;
        for(const auto& el : noted)
        {
            if(!seen.insert(el.get()).second)
                continue;
            element::ptr top = el;
            while(top && top != m_root)
                top = top->parent();
            bool in_svg = false;
            for(auto p = el->parent(); p && !in_svg; p = p->parent())
                in_svg = dynamic_cast<const el_svg*>(p.get()) != nullptr;
            const auto tag = std::dynamic_pointer_cast<html_tag>(el);
            if(top != m_root || in_svg || !tag)
                continue;
            uses read;
            tag->matched_var_uses(read);
            for(const char* attr : {"style", animated_style_attribute})
            {
                if(const char* text = el->get_attr(attr))
                    declared_uses(text, read);
            }
            for(const auto& child : el->m_children)
            {
                if(child->tag() != __tag_before_ && child->tag() != __tag_after_)
                    continue;
                if(const auto pseudo = std::dynamic_pointer_cast<html_tag>(child))
                    pseudo->matched_var_uses(read);
            }
            for(auto& use : read)
            {
                if(use.first.compare(0, 2, "--") != 0) // custom property names keep their case, as CSS compares them
                    lcase(use.first);
            }
            readers.emplace_back(el, std::move(read));
        }
        auto names_changed = [&changed](const std::vector<std::string>& names) {
            return std::any_of(names.begin(), names.end(), [&changed](const std::string& n) { return changed.count(n) != 0; });
        };
        // A custom property declared from a changed one changed too, wherever it is declared (a declarer
        // elsewhere widens what is judged).
        for(bool grew = true; grew;)
        {
            grew = false;
            for(const auto& [el, read] : readers)
            {
                for(const auto& [property, names] : read)
                {
                    if(property.compare(0, 2, "--") == 0 && !changed.count(property) && names_changed(names))
                        grew = changed.insert(property).second || grew;
                }
            }
        }
        for(const auto& [el, read] : readers)
        {
            std::string offending;
            bool        order   = false;
            bool        reached = false;
            for(const auto& [property, names] : read)
            {
                if(property.compare(0, 2, "--") == 0 || !names_changed(names))
                    continue;
                reached = true;
                if(!paint_only_property(property) && !unrendered_property(property) && !geometry_only_property(property) &&
                   !text_property(property))
                {
                    if(offending.empty() || property < offending)
                        offending = property;
                }
                order = order || paint_order_property(property);
            }
            if(!offending.empty())
            {
                note_replacement(el, "var(): " + offending);
                continue;
            }
            if(!reached)
                continue;
            if(order)
                m_patch_paint_order.insert(el.get());
            m_patch_quiet.erase(el.get());
            if(std::find(m_patch_restyle.begin(), m_patch_restyle.end(), el) == m_patch_restyle.end())
                m_patch_restyle.push_back(el);
        }
    }

    bool document::ids_selectable()
    {
        if(m_ids_selectable >= 0)
            return m_ids_selectable != 0;
        static const bool disabled = getenv("LH_NO_ID_SHARE") != nullptr;
        std::function<bool(const css_selector&)> sees_ids = [&](const css_selector& selector) {
            for(const css_selector* sel = &selector; sel; sel = sel->m_left.get())
            {
                for(const auto& attr : sel->m_right.m_attrs)
                {
                    if(attr.type == select_id || (attr.type == select_attr && t_strcasecmp(_s(attr.name).c_str(), "id") == 0))
                        return true;
                    for(const auto& inner : attr.selector_list)
                    {
                        if(inner && sees_ids(*inner))
                            return true;
                    }
                }
            }
            return false;
        };
        bool seen = disabled;
        for(const css* sheet : {&m_master_css, &m_styles, &m_user_css})
        {
            for(const auto& sel : sheet->selectors())
            {
                if(seen)
                    break;
                seen = sel && sees_ids(*sel);
            }
        }
        m_ids_selectable = seen ? 1 : 0;
        return seen;
    }

    bool document::style_sharing_enabled() const
    {
        static const bool enabled = getenv("LH_NO_STYLE_SHARING") == nullptr;
        return enabled;
    }

    void document::set_document_mode(document_mode mode)
    {
        m_mode = mode;
    }

    // Telegram (VENDOR.md edit 79): the master sheet parsed as finalize parses it, through its cache, under the
    // container's environment as it is now.
    css document::parsed_master(const std::string& master_styles)
    {
        css parsed;
        static std::mutex&                           master_cache_mutex = *new std::mutex;
        static std::unordered_map<std::string, css>& master_cache = *new std::unordered_map<std::string, css>;
        const bool                                  cacheable =
            master_styles.find("@media") == std::string::npos && master_styles.find("@import") == std::string::npos;
        bool hit = false;
        // Telegram (VENDOR.md edit 13): light-dark() resolves at parse, so the cache is keyed by the scheme too.
        media_features scheme_media;
        container()->get_media_features(scheme_media);
#if 0
        const std::string master_key =
            std::string(scheme_media.color_scheme ? "\x03" : "\x02") + master_styles;
#else
        // Telegram (VENDOR.md edit 29.7): and by the container's sanitizer key.
        const uint32_t    master_sanitizer = container()->sanitizer_key();
        const std::string master_key       = std::string(scheme_media.color_scheme ? "\x03" : "\x02") +
                                       std::string(reinterpret_cast<const char*>(&master_sanitizer), sizeof master_sanitizer) +
                                       master_styles + environment_key(master_styles); // edit 79
#endif
        if(cacheable)
        {
            std::lock_guard<std::mutex> lock(master_cache_mutex);
#if 0
            auto                        it = master_cache.find(master_styles);
#else
            auto                        it = master_cache.find(master_key); // Telegram (VENDOR.md edit 13)
#endif
            if(it != master_cache.end())
            {
                parsed = it->second;
                hit    = true;
            }
        }
        if(!hit)
        {
            container()->trusted_styles(true);
            parsed.set_layered_origins(true); // Telegram (VENDOR.md edit 41)
            parsed.parse_css_stylesheet(master_styles, "", shared_from_this());
            container()->trusted_styles(false);
            parsed.sort_selectors();
            if(cacheable)
            {
                std::lock_guard<std::mutex> lock(master_cache_mutex);
                if(master_cache.size() > 64)
                    master_cache.clear();
#if 0
                master_cache.emplace(master_styles, parsed);
#else
                master_cache.emplace(master_key, parsed); // Telegram (VENDOR.md edit 13): keyed by the scheme
#endif
            }
        }
        return parsed;
    }

    // Telegram (VENDOR.md edit 79): the document's sheets (m_css) parsed as finalize parses them, through their cache,
    // under the container's environment as it is now.
    css document::parsed_author()
    {
        css            parsed;
        media_features scheme_media;
        container()->get_media_features(scheme_media);
        // Parsed and sorted document stylesheets are immutable, so documents built from the same
        // <style> text share one parse. Media and imports register per-document state while parsing,
        // so sheets that use them are parsed every time.
        static std::mutex&                           styles_cache_mutex = *new std::mutex;
        static std::unordered_map<std::string, css>& styles_cache = *new std::unordered_map<std::string, css>;
        std::string                                 styles_key;
        bool                                        styles_cacheable = !m_css.empty();
        for(const auto& css : m_css)
        {
            if(css.media != "" || css.text.find("@media") != std::string::npos || css.text.find("@import") != std::string::npos)
            {
                styles_cacheable = false;
                break;
            }
        }
        bool styles_hit = false;
        if(styles_cacheable)
        {
            styles_key.push_back(static_cast<char>('0' + static_cast<int>(m_mode)));
            // Telegram (VENDOR.md edit 13): keyed by the container's scheme too.
            styles_key.push_back(scheme_media.color_scheme ? '\x03' : '\x02');
            // Telegram (VENDOR.md edit 29.7): and by the container's sanitizer key.
            {
                const uint32_t sanitizer = container()->sanitizer_key();
                styles_key.append(reinterpret_cast<const char*>(&sanitizer), sizeof sanitizer);
            }
            for(const auto& css : m_css)
            {
                styles_key.append(css.baseurl);
                styles_key.push_back('\x1e');
                styles_key.append(css.text);
                styles_key.append(environment_key(css.text)); // edit 79
                styles_key.push_back('\x1f');
            }
            std::lock_guard<std::mutex> lock(styles_cache_mutex);
            auto                        it = styles_cache.find(styles_key);
            if(it != styles_cache.end())
            {
                parsed     = it->second;
                styles_hit = true;
            }
        }
        if(!styles_hit)
        {
            // parse style sheets linked in document
            for(const auto& css : m_css)
            {
                media_query_list_list::ptr media;
                if(css.media != "")
                {
                    // Telegram (VENDOR.md edit 29.3): a <style media> the container refuses is not applied.
                    if(!container()->sanitize_media_query(normalize(css.media, f_componentize)))
                    {
                        parsed.end_sheet(); // Telegram (VENDOR.md edit 81)
                        continue;
                    }
                    auto mq_list = parse_media_query_list(css.media, shared_from_this());
                    media        = std::make_shared<media_query_list_list>();
                    media->add(mq_list);
                }
                parsed.parse_css_stylesheet(css.text, css.baseurl, shared_from_this(), media);
                parsed.end_sheet(); // Telegram (VENDOR.md edit 81)
            }
            // Sort css selectors using CSS rules.
            parsed.sort_selectors();
            if(styles_cacheable)
            {
                std::lock_guard<std::mutex> lock(styles_cache_mutex);
                if(styles_cache.size() > 128)
                    styles_cache.clear();
                styles_cache.emplace(std::move(styles_key), parsed);
            }
        }

        return parsed;
    }

    // Telegram (VENDOR.md edit 79): viewport units fold to pixels at parse (edit 11), so a text that may hold one is
    // cached per viewport.
    std::string document::environment_key(const std::string& text) const
    {
        if(!text_may_hold_viewport_unit(text))
            return std::string();
        media_features media;
        m_container->get_media_features(media);
        return "\x04" + std::to_string(media.width.value()) + "x" + std::to_string(media.height.value());
    }

    void document::finalize_from_external_root(const std::shared_ptr<element>& root, const std::string& base_master_styles,
                                               const std::string& user_styles)
    {
        invalidate_paint();
        // Finalization accumulates state that is never rolled back: the parsed stylesheets, the media
        // lists, the tabular elements, the render tree, and the used selectors of every element. A
        // second run would duplicate all of it, so a document is finalized once, exactly like a parsed
        // one. Build a new document to rebuild.
        if(m_finalized)
        {
            return;
        }
        m_finalized = true;

        m_root = root;

        const std::string master_styles =
            m_mode == quirks_mode && base_master_styles != ""
                ? base_master_styles + "\ntable { font-size: medium; font-weight: normal; font-style: normal; }\n"
                : base_master_styles;
        // Telegram (VENDOR.md edit 79): kept, to be parsed again under a new environment.
        m_master_styles = master_styles;
        if(master_styles != "")
            m_master_css = parsed_master(master_styles);
        if(user_styles != "")
        {
            container()->trusted_styles(true);
            m_user_css.parse_css_stylesheet(user_styles, "", shared_from_this());
            container()->trusted_styles(false);
            m_user_css.sort_selectors();
        }

        // Let's process created elements tree
        if(m_root)
        {
            container()->get_media_features(m_media);

            m_root->set_pseudo_class(_root_, true);
            count_master_content_owners(); // Telegram (VENDOR.md edit 84)

            // Telegram (VENDOR.md edit 18): the caller's matching gate, asked before the master sheet's pass with its rule
            // count and a bound of the elements it tests them against; declined, nothing is matched and the document is
            // left unfinished.
            if(m_matching_gate &&
               !m_matching_gate(m_master_css.selectors().size(), matching_bound(m_root, pseudo_element_creators({&m_master_css}))))
            {
                m_matching_gated = true;
                return;
            }

            // Telegram (VENDOR.md edit 84): the limits the style pass reaches, in order, and its content's transients.
            m_style_pass_limits.clear();
            m_recording_style_pass = true;
            m_generated_transient  = 0;
            // apply master CSS
            m_root->apply_stylesheet(m_master_css);

            // parse elements attributes
            m_root->parse_attributes();

            m_styles        = parsed_author(); // Telegram (VENDOR.md edit 79)
            m_sheets_parsed = true;            // Telegram (VENDOR.md edit 81)

            // Apply media features.
            update_media_lists(m_media);

            // Telegram (VENDOR.md edit 18): the gate again, before the author and host sheets' passes.
            if(m_matching_gate && !m_matching_gate(m_styles.selectors().size() + m_user_css.selectors().size(),
                                                   matching_bound(m_root, pseudo_element_creators())))
            {
                m_matching_gated = true;
                return;
            }

            m_style_rule_bytes = -1; // Telegram (VENDOR.md edit 21): the sheets are parsed
            // Apply parsed styles.
            m_root->apply_stylesheet(m_styles);

            // Apply user styles if any
            m_root->apply_stylesheet(m_user_css);
            m_recording_style_pass = false; // Telegram (VENDOR.md edit 84)

            // Initialize element::m_css
            m_root->compute_styles();

            // Create rendering tree
            m_table_cells = 0;
            m_observed.clear();   // Telegram (VENDOR.md edit 20): a build's render tree is reported by no one
            m_root_render = m_root->create_render_item(nullptr);
            m_render_tree_serial++;
            m_layout_marked.clear();
            m_relayout_roots.clear();
            m_layout_before_valid = false;

            // Now the m_tabular_elements is filled with tabular elements.
            // We have to check the tabular elements for missing table elements
            // and create the anonymous boxes in visual table layout
            fix_tables_layout();

            // Finally initialize elements
            // init() returns pointer to the render_init element because it can change its type
            if(m_root_render)
            {
                m_root_render = m_root_render->init();
            }
        }
    }

    // https://html.spec.whatwg.org/multipage/parsing.html#change-the-encoding
    encoding adjust_meta_encoding(encoding meta_encoding, encoding current_encoding)
    {
        // 1.
        if(current_encoding == encoding::utf_16le || current_encoding == encoding::utf_16be)
        {
            return current_encoding;
        }

        // 2.
        if(meta_encoding == encoding::utf_16le || meta_encoding == encoding::utf_16be)
        {
            return encoding::utf_8;
        }

        // 3.
        if(meta_encoding == encoding::x_user_defined)
        {
            return encoding::windows_1252;
        }

        // 4,5,6.
        return meta_encoding;
    }

    // https://html.spec.whatwg.org/multipage/parsing.html#parsing-main-inhead:change-the-encoding
    encoding get_meta_encoding(GumboNode* root)
    {
        // find <head>
        GumboNode* head = nullptr;
        for(size_t i = 0; i < root->v.element.children.length; i++)
        {
            auto* node = static_cast<GumboNode*>(root->v.element.children.data[i]);
            if(node->type == GUMBO_NODE_ELEMENT && node->v.element.tag == GUMBO_TAG_HEAD)
            {
                head = node;
                break;
            }
        }
        if(!head)
        {
            return encoding::null;
        }

        // go through <meta> tags in <head>
        for(size_t i = 0; i < head->v.element.children.length; i++)
        {
            auto* node = static_cast<GumboNode*>(head->v.element.children.data[i]);
            if(node->type != GUMBO_NODE_ELEMENT || node->v.element.tag != GUMBO_TAG_META)
            {
                continue;
            }

            auto* charset    = gumbo_get_attribute(&node->v.element.attributes, "charset");
            auto* http_equiv = gumbo_get_attribute(&node->v.element.attributes, "http-equiv");
            auto* content    = gumbo_get_attribute(&node->v.element.attributes, "content");
            // 1. If the element has a charset attribute...
            if(charset)
            {
                auto encoding = get_encoding(charset->value);
                if(encoding != encoding::null)
                {
                    return encoding;
                }
            }
            // 2. Otherwise, if the element has an http-equiv attribute...
            else if(http_equiv && t_strcasecmp(http_equiv->value, "content-type") == 0 && content)
            {
                auto encoding = extract_encoding_from_meta_element(content->value);
                if(encoding != encoding::null)
                {
                    return encoding;
                }
            }
        }

        return encoding::null;
    }

    // substitute for gumbo_parse that handles encodings
    GumboOutput* document::parse_html(estring str)
    {
        // https://html.spec.whatwg.org/multipage/parsing.html#the-input-byte-stream
        encoding_sniffing_algorithm(str);
        // cannot store output in local variable because gumbo keeps pointers into it,
        // which will be accessed later in gumbo_tag_from_original_text
        if(str.encoding == encoding::utf_8)
        {
            m_text = str;
        } else
        {
            decode(str, str.encoding, m_text);
        }

        // Gumbo does not support callbacks on node creation, so we cannot change encoding while parsing.
        // Instead, we parse entire file and then handle <meta> tags.

        // Using gumbo_parse_with_options to pass string length (m_text may contain NUL chars).
        GumboOutput* output = gumbo_parse_with_options(&kGumboDefaultOptions, m_text.data(), m_text.size());

        if(str.confidence == confidence::certain)
        {
            return output;
        }

        // Otherwise: confidence is tentative.

        // If valid HTML encoding is specified in <meta> tag...
        encoding meta_encoding = get_meta_encoding(output->root);
        if(meta_encoding != encoding::null)
        {
            // ...and it is different from currently used encoding...
            encoding new_encoding = adjust_meta_encoding(meta_encoding, str.encoding);
            if(new_encoding != str.encoding)
            {
                // ...reparse with the new encoding.
                gumbo_destroy_output(&kGumboDefaultOptions, output);
                m_text.clear();

                if(new_encoding == encoding::utf_8)
                {
                    m_text = str;
                } else
                {
                    decode(str, new_encoding, m_text);
                }
                output = gumbo_parse_with_options(&kGumboDefaultOptions, m_text.data(), m_text.size());
            }
        }

        return output;
    }

    void document::create_node(void* gnode, elements_list& elements, bool parseTextNode, bool process_root)
    {
        auto* node = static_cast<GumboNode*>(gnode);
        switch(node->type)
        {
        case GUMBO_NODE_ELEMENT:
            {
                if(process_root)
                {
                    string_map      attrs;
                    GumboAttribute* attr = nullptr;
                    for(unsigned int i = 0; i < node->v.element.attributes.length; i++)
                    {
                        attr              = static_cast<GumboAttribute*>(node->v.element.attributes.data[i]);
                        attrs[attr->name] = attr->value;
                    }

                    element::ptr ret;
                    const char*  tag = gumbo_normalized_tagname(node->v.element.tag);
                    std::string  name;
                    if(tag[0])
                    {
                        name = tag;
                    } else if(node->v.element.original_tag.data && node->v.element.original_tag.length)
                    {
                        gumbo_tag_from_original_text(&node->v.element.original_tag);
                        name.assign(node->v.element.original_tag.data, node->v.element.original_tag.length);
                    }
                    if(!name.empty())
                    {
                        if(m_build_depth >= max_build_depth || m_build_elements >= max_build_elements)
                        {
                            m_container->sanitizer_limit(m_build_depth >= max_build_depth ? "depth" : "elements");
                            m_build_limited = true;
                            break;
                        }
                        if(!m_container->sanitize_element(name, node->v.element.tag_namespace == GUMBO_NAMESPACE_SVG, attrs))
                        {
                            break;
                        }
                        ret = create_element(name.c_str(), attrs);
                        m_build_elements++;
                    }
                    if(!strcmp(tag, "script"))
                    {
                        parseTextNode = false;
                    }
                    if(ret)
                    {
                        elements_list child;
                        m_build_depth++;
                        for(unsigned int i = 0; i < node->v.element.children.length; i++)
                        {
                            child.clear();
                            create_node(static_cast<GumboNode*>(node->v.element.children.data[i]), child, parseTextNode,
                                        true);
                            std::for_each(child.begin(), child.end(),
                                          [&ret](element::ptr& el) { ret->appendChild(el); });
                        }
                        m_build_depth--;
                        elements.push_back(ret);
                    }
                } else
                {
                    for(unsigned int i = 0; i < node->v.element.children.length; i++)
                    {
                        create_node(static_cast<GumboNode*>(node->v.element.children.data[i]), elements, parseTextNode,
                                    true);
                    }
                }
            }
            break;
        case GUMBO_NODE_TEXT:
            {
                const size_t before = elements.size();
                if(!parseTextNode)
                {
                    // Telegram (VENDOR.md edit 10): no text piece past the cap.
                    if(!text_element_allowed())
                        m_build_limited = true;
                    else
                    elements.push_back(std::make_shared<el_text>(node->v.text.text, shared_from_this()));
                } else
                {
                    m_container->split_text(
                        node->v.text.text,
                        [this, &elements](const char* text) {
                            if(!text_element_allowed())
                                m_build_limited = true;
                            else
                            elements.push_back(std::make_shared<el_text>(text, shared_from_this()));
                        },
                        [this, &elements](const char* text) {
                            if(!text_element_allowed())
                                m_build_limited = true;
                            else
                            elements.push_back(std::make_shared<el_space>(text, shared_from_this()));
                        });
                }
            }
            break;
        case GUMBO_NODE_CDATA:
            {
                element::ptr ret = std::make_shared<el_cdata>(shared_from_this());
                ret->set_data(node->v.text.text);
                elements.push_back(ret);
            }
            break;
        case GUMBO_NODE_COMMENT:
            {
                element::ptr ret = std::make_shared<el_comment>(shared_from_this());
                ret->set_data(node->v.text.text);
                elements.push_back(ret);
            }
            break;
        case GUMBO_NODE_WHITESPACE:
            {
                std::string str = node->v.text.text;
                for(size_t i = 0; i < str.length(); i++)
                {
                    // Telegram (VENDOR.md edit 10): no text piece past the cap.
                    if(!text_element_allowed())
                    {
                        m_build_limited = true;
                        break;
                    }
                    elements.push_back(std::make_shared<el_space>(str.substr(i, 1).c_str(), shared_from_this()));
                }
            }
            break;
        default:
            break;
        }
    }

    element::ptr document::create_element(const char* tag_name, const string_map& attributes)
    {
        element::ptr  newTag;
        document::ptr this_doc = shared_from_this();
        if(m_container)
        {
            newTag = m_container->create_element(tag_name, attributes, this_doc);
        }
        if(!newTag)
        {
            if(!strcmp(tag_name, "br"))
            {
                newTag = std::make_shared<el_break>(this_doc);
            } else if(!strcmp(tag_name, "p"))
            {
                newTag = std::make_shared<el_para>(this_doc);
            } else if(!strcmp(tag_name, "img") || !strcmp(tag_name, "canvas"))
            {
                newTag = std::make_shared<el_image>(this_doc);
            } else if(!strcmp(tag_name, "table"))
            {
                newTag = std::make_shared<el_table>(this_doc);
            } else if(!strcmp(tag_name, "td") || !strcmp(tag_name, "th"))
            {
                newTag = std::make_shared<el_td>(this_doc);
            } else if(!strcmp(tag_name, "link"))
            {
                newTag = std::make_shared<el_link>(this_doc);
            } else if(!strcmp(tag_name, "title"))
            {
                newTag = std::make_shared<el_title>(this_doc);
            } else if(!strcmp(tag_name, "a"))
            {
                newTag = std::make_shared<el_anchor>(this_doc);
            } else if(!strcmp(tag_name, "tr"))
            {
                newTag = std::make_shared<el_tr>(this_doc);
            } else if(!strcmp(tag_name, "style"))
            {
                newTag = std::make_shared<el_style>(this_doc);
            } else if(!strcmp(tag_name, "base"))
            {
                newTag = std::make_shared<el_base>(this_doc);
            } else if(!strcmp(tag_name, "body"))
            {
                newTag = std::make_shared<el_body>(this_doc);
            } else if(!strcmp(tag_name, "div"))
            {
                newTag = std::make_shared<el_div>(this_doc);
            } else if(!strcmp(tag_name, "script"))
            {
                newTag = std::make_shared<el_script>(this_doc);
            } else if(!strcmp(tag_name, "font"))
            {
                newTag = std::make_shared<el_font>(this_doc);
            } else if(!strcmp(tag_name, "svg"))
            {
                newTag = std::make_shared<el_svg>(this_doc);
            } else if(!strcmp(tag_name, "input"))
            {
                newTag = std::make_shared<el_input>(this_doc);
            } else if(!strcmp(tag_name, "select"))
            {
                newTag = std::make_shared<el_select>(this_doc);
            } else if(!strcmp(tag_name, "button"))
            {
                newTag = std::make_shared<el_button>(this_doc);
            } else if(!strcmp(tag_name, "textarea"))
            {
                newTag = std::make_shared<el_textarea>(this_doc);
            } else if(!strcmp(tag_name, "fieldset"))
            {
                newTag = std::make_shared<el_fieldset>(this_doc);
            } else if(!strcmp(tag_name, "progress") || !strcmp(tag_name, "meter"))
            {
                newTag = std::make_shared<el_meter>(this_doc);
            } else
            {
                newTag = std::make_shared<html_tag>(this_doc);
            }
        }

        if(newTag)
        {
            newTag->set_tagName(tag_name);
            for(const auto& attribute : attributes)
            {
                newTag->set_attr(attribute.first.c_str(), attribute.second.c_str());
            }
        }

        return newTag;
    }

    uint_ptr document::add_font(const font_description& descr, font_metrics* fm)
    {
        uint_ptr ret = 0;

        std::string key = descr.hash();

        if(m_fonts.find(key) == m_fonts.end())
        {
            font_item fi = {0, {}};

            fi.font      = m_container->create_font(descr, this, &fi.metrics);
            m_fonts[key] = fi;
            ret          = fi.font;
            if(fm)
            {
                *fm = fi.metrics;
            }
        }
        return ret;
    }

    uint_ptr document::get_font(const font_description& descr, font_metrics* fm)
    {
        if(descr.size == 0_px)
        {
            // Telegram (VENDOR.md edit 18): no font has no metrics. Left as they were, an element restyled to font-size 0
            // (an attribute patch, edit 17) kept its old line height where a fresh one has none.
            if(fm)
                *fm = font_metrics();
            return 0;
        }

        auto key = descr.hash();

        auto el = m_fonts.find(key);

        if(el != m_fonts.end())
        {
            if(fm)
            {
                *fm = el->second.metrics;
            }
            return el->second.font;
        }
        return add_font(descr, fm);
    }

    std::atomic<uint64_t> document::s_layout_hits{0};
    std::atomic<uint64_t> document::s_layout_misses{0};
    std::atomic<uint64_t> document::s_layout_mismatches{0};

    bool document::layout_cache_enabled() const
    {
        static const bool disabled = getenv("LH_NO_LAYOUT_CACHE") != nullptr;
        return !disabled;
    }

    bool document::layout_cache_check() const
    {
        static const bool check = getenv("LH_LAYOUT_CACHE_CHECK") != nullptr;
        return check;
    }

    namespace
    {
        template <class F> void walk_boxes(render_item* item, float x, float y, bool unsafe, F&& visit)
        {
            const css_properties& css = item->src_el()->css();
            unsafe = unsafe || css.get_position() == element_position_absolute || css.get_position() == element_position_fixed ||
                     css.is_paint_group();
            const position& pos = item->pos_const();
            visit(item, x, y, unsafe);
            unsafe = unsafe || !css.get_transform().empty() || is_one_of(css.get_overflow(), overflow_scroll, overflow_auto);
            const float cx = x + pos.x.value();
            const float cy = y + pos.y.value();
            for(const auto& child : item->children())
                walk_boxes(child.get(), cx, cy, unsafe, visit);
        }

    }

    void document::snapshot_layout()
    {
        m_layout_before.clear();
        m_layout_before.reserve(m_layout_before.capacity());
        walk_boxes(m_root_render.get(), 0, 0, false, [this](const render_item* item, float x, float y, bool) {
            position box  = item->pos_const();
            box.x        += pixel_t(x);
            box.y        += pixel_t(y);
            m_layout_before.push_back({item, box});
        });
        m_layout_before_valid = true;
    }

    pixel_t document::render(pixel_t max_width, render_type rt)
    {
        invalidate_paint();
        // Telegram (VENDOR.md edit 202): each layout has the whole budget.
        m_layouts_fresh      = 0;
        m_layout_over_budget = false;
        pixel_t ret = 0_px;
        if(m_root && m_root_render)
        {
            position viewport;
            m_container->get_viewport(viewport);
            if(!(viewport == m_layout_viewport))
            {
                m_layout_viewport = viewport;
                invalidate_layout_cache();
            }
            m_layout_marked.clear();
            containing_block_context cb_context;
            cb_context.width       = max_width;
            cb_context.width.type  = containing_block_context::cbc_value_type_absolute;
            cb_context.height      = viewport.height;
            cb_context.height.type = containing_block_context::cbc_value_type_absolute;

            if(rt == render_fixed_only)
            {
                m_fixed_boxes.clear();
                m_root_render->render_positioned(rt);
            } else
            {
                static const bool refetch = getenv("LH_NO_POSITIONED_REUSE") != nullptr;
                if(refetch || m_positioned_epoch != m_style_epoch || m_positioned_tree != m_render_tree_serial)
                {
                    m_has_positioned   = m_root_render->fetch_positioned();
                    m_positioned_epoch = m_style_epoch;
                    m_positioned_tree  = m_render_tree_serial;
                }
                ret = m_root_render->render(0_px, 0_px, cb_context, nullptr).natural_width;
                for(render_item* item : m_relayout_roots)
                    item->relayout();
                m_relayout_roots.clear();
                m_layout_after_render = true;
                if(m_has_positioned)
                {
                    m_fixed_boxes.clear();
                    m_root_render->render_positioned(rt);
                }
                m_size.width  = 0;
                m_size.height = 0;
                m_root_render->calc_document_size(m_size);
                m_replaced_hold.clear(); // Telegram (VENDOR.md edit 74): the layout let go of the replaced items
            }
        }
        // Telegram (VENDOR.md edit 20): the boxes this layout changed, each against what it was before.
        if(m_render_observer)
            report_observed_geometry();
        return ret;
    }

    // Telegram (VENDOR.md edit 20): the render observer.
    void document::set_render_observer(render_observer* observer)
    {
        m_render_observer = observer;
        m_observed.clear();
        m_patch_paint_order.clear();
        m_observe_epoch = m_observe_epoch + 1 == 0 ? 1 : m_observe_epoch + 1;
    }

    void document::report_observed_geometry()
    {
        std::vector<render_item*> items;
        items.swap(m_observed);
        // The next layout's first writes save again.
        m_observe_epoch = m_observe_epoch + 1 == 0 ? 1 : m_observe_epoch + 1;
        for(render_item* item : items)
        {
            const unsigned what = item->observed_change();
            if(what && m_render_observer)
                m_render_observer->item_geometry_changed(item, what);
        }
    }

    void document::draw(uint_ptr hdc, pixel_t x, pixel_t y, const position* clip, bool cull)
    {
        if(m_root && m_root_render)
        {
            const bool saved = m_cull_paint;
            m_cull_paint     = cull && clip && !g_paint_trace;
            if(!m_root->css().get_clip_path().empty())
            {
                m_root_render->draw_group(hdc, x, y, clip, m_root_render);
            } else
            {
#if 0
                m_root->draw(hdc, x, y, clip, m_root_render);
#else
                paint_or_visit(m_root_render, draw_root, hdc, x, y, clip);   // Telegram (VENDOR.md edit 20)
#endif
                m_root_render->draw_stacking_context(hdc, x, y, clip, true);
            }
            m_cull_paint = saved;
        }
    }

    pixel_t document::to_pixels(const css_length& val, const font_metrics& metrics, pixel_t size) const
    {
        if(val.is_predefined())
        {
            return 0_px;
        }
        // Telegram (VENDOR.md edit 48): a calc at `size`, its font-relative terms by `metrics`.
        if(val.is_calc())
        {
            return val.calc_value(size, calc_fonts_for(metrics));
        }
        // Telegram: viewport_changed() computes styles again only for a document that resolved a viewport unit.
        if(val.units() == css_units_vw || val.units() == css_units_vh || val.units() == css_units_vmin || val.units() == css_units_vmax)
            m_viewport_units = true;
        pixel_t ret;
        switch(val.units())
        {
        case css_units_percentage:
            ret = val.calc_percent(size);
            break;
        case css_units_em:
            ret = metrics.font_size * val.val();
            break;

        // https://drafts.csswg.org/css-values-4/#absolute-lengths
        case css_units_pt:
            ret = m_container->pt_to_px(val.val());
            break;
        case css_units_in:
            ret = m_container->pt_to_px(val.val() * 72); // 1in = 72pt
            break;
        case css_units_pc:
            ret = m_container->pt_to_px(val.val() * 12); // 1pc = (1/6)in = 12pt
            break;
        case css_units_cm:
            ret = m_container->pt_to_px(val.val() * 72 / 2.54f); // 1cm = (1/2.54)in = (72/2.54)pt
            break;
        case css_units_mm:
            ret = m_container->pt_to_px(val.val() * 72 / 2.54f / 10);
            break;

        case css_units_vw:
            ret = pixel_t(m_media.width.value() * val.val() / 100.0f);
            break;
        case css_units_vh:
            ret = pixel_t(m_media.height.value() * val.val() / 100.0f);
            break;
        case css_units_vmin:
            ret = pixel_t(std::min(m_media.height.value(), m_media.width.value()) * val.val() / 100.0f);
            break;
        case css_units_vmax:
            ret = pixel_t(std::max(m_media.height.value(), m_media.width.value()) * val.val() / 100.0f);
            break;
        case css_units_rem:
            ret = pixel_t(m_root->css().get_font_size().value() * val.val());
            break;
        case css_units_ex:
            ret = pixel_t(metrics.x_height.value() * val.val());
            break;
        case css_units_ch:
            ret = pixel_t(metrics.ch_width.value() * val.val());
            break;
        default:
            ret = pixel_t(val.val());
            break;
        }
        return ret;
    }

    // Telegram (VENDOR.md edit 48).
    calc_fonts document::calc_fonts_for(const font_metrics& metrics) const
    {
        calc_fonts fonts;
        fonts.em  = double(metrics.font_size);
        fonts.rem = m_root ? double(m_root->css().get_font_size().value()) : double(metrics.font_size);
        fonts.ex  = double(metrics.x_height.value());
        fonts.ch  = double(metrics.ch_width.value());
        return fonts;
    }

    void document::cvt_units(css_length& val, const font_metrics& metrics, pixel_t size) const
    {
        if(val.is_predefined())
        {
            return;
        }
        // Telegram (VENDOR.md edit 48): font-relative terms fold into px now; a calc left without a percentage is a
        // plain px length, and one with a percentage stays deferred to layout (calc_percent).
        if(val.is_calc())
        {
            const calc_fonts fonts  = calc_fonts_for(metrics);
            calc_ref         folded = calc_node::fold_fonts(val.calc(), fonts);
            if(!folded->has_percent())
                val.set_value(float(folded->eval(0, fonts)), css_units_px);
            else
                val.set_calc(std::move(folded));
            return;
        }
        if(val.units() != css_units_percentage)
        {
            val.set_value(static_cast<float>(to_pixels(val, metrics, size)), css_units_px);
        }
    }

    pixel_t document::width() const
    {
        return m_size.width;
    }

    pixel_t document::height() const
    {
        return m_size.height;
    }

    void document::add_stylesheet(const char* str, const char* baseurl, const char* media)
    {
        // Telegram (VENDOR.md edit 81): once finalize has parsed the sheets, apply_sheets reads them from the tree (a
        // <style> a patch inserts is parsed by its parse_attributes too).
        if(str && str[0] && !m_sheets_parsed)
        {
            m_style_rule_bytes = -1; // Telegram (VENDOR.md edit 21)
            m_css.emplace_back(str, baseurl, media);
        }
    }

    bool document::on_mouse_over(pixel_t x, pixel_t y, pixel_t client_x, pixel_t client_y,
                                 const std::function<void(const position&)>& redraw_box)
    {
        invalidate_paint();
        if(!m_root || !m_root_render)
        {
            return false;
        }

        element::ptr over_el = m_root_render->get_element_by_point(x, y, client_x, client_y, nullptr);

        bool state_was_changed = false;

        if(over_el != m_over_element)
        {
            if(m_over_element)
            {
                if(m_over_element->on_mouse_leave())
                {
                    m_container->on_mouse_event(m_over_element, mouse_event_leave);
                    state_was_changed = true;
                }
            }
            m_over_element = over_el;
        }

        std::string cursor;

        if(m_over_element)
        {
            if(m_over_element->on_mouse_over())
            {
                state_was_changed = true;
            }
            cursor = m_over_element->css().get_cursor();
        }

        m_container->set_cursor(cursor.c_str());

        if(state_was_changed)
        {
            m_container->on_mouse_event(m_over_element, mouse_event_enter);
            return m_root->find_styles_changes(redraw_box);
        }
        return false;
    }

    std::vector<scroll_values> document::on_scroll(pixel_t dx, pixel_t dy, pixel_t x, pixel_t y, pixel_t client_x,
                                                   pixel_t client_y) const
    {
        invalidate_paint();
        if(dy == 0_px && dx == 0_px)
        {
            return {};
        }

        element::ptr vscroll_el;
        element::ptr hscroll_el;

        if(dy != 0_px)
        {
            vscroll_el = m_root_render->get_element_by_point(
                x, y, client_x, client_y,
                [dy](const std::shared_ptr<render_item>& el) -> bool { return el->is_v_scrollable(dy); });
        }

        if(dx != 0_px)
        {
            hscroll_el = m_root_render->get_element_by_point(
                x, y, client_x, client_y,
                [dx](const std::shared_ptr<render_item>& el) -> bool { return el->is_h_scrollable(dx); });
        }

        if(!vscroll_el && !hscroll_el)
        {
            return {};
        }

        if(vscroll_el == hscroll_el)
        {
            scroll_values sv;
            sv.dx         = hscroll_el->h_scroll(dx);
            sv.dy         = vscroll_el->v_scroll(dy);
            sv.scroll_box = hscroll_el->get_placement();
            return {sv};
        }

        std::vector<scroll_values> ret;
        ret.reserve(2);

        if(vscroll_el)
        {
            scroll_values sv;
            sv.dy         = vscroll_el->v_scroll(dy);
            sv.scroll_box = vscroll_el->get_placement();
            ret.push_back(sv);
        }

        if(hscroll_el)
        {
            scroll_values sv;
            sv.dx         = hscroll_el->h_scroll(dx);
            sv.scroll_box = hscroll_el->get_placement();
            ret.push_back(sv);
        }

        return ret;
    }

    bool document::on_mouse_leave(const std::function<void(const position&)>& redraw_box)
    {
        invalidate_paint();
        if(!m_root || !m_root_render)
        {
            return false;
        }
        if(m_over_element)
        {
            auto el        = m_over_element;
            m_over_element = nullptr;
            if(el->on_mouse_leave())
            {
                m_container->on_mouse_event(el, mouse_event_leave);
                return m_root->find_styles_changes(redraw_box);
            }
        }
        return false;
    }

    bool document::on_lbutton_down(pixel_t x, pixel_t y, pixel_t client_x, pixel_t client_y,
                                   const std::function<void(const position&)>& redraw_box)
    {
        invalidate_paint();
        if(!m_root || !m_root_render)
        {
            return false;
        }

        element::ptr over_el = m_root_render->get_element_by_point(x, y, client_x, client_y, nullptr);
        m_active_element     = over_el;

        bool state_was_changed = false;

        if(over_el != m_over_element)
        {
            if(m_over_element)
            {
                if(m_over_element->on_mouse_leave())
                {
                    m_container->on_mouse_event(m_over_element, mouse_event_leave);
                    state_was_changed = true;
                }
            }
            m_over_element = over_el;
            if(m_over_element)
            {
                if(m_over_element->on_mouse_over())
                {
                    state_was_changed = true;
                }
            }
        }

        std::string cursor;

        if(m_over_element)
        {
            if(m_over_element->on_lbutton_down())
            {
                state_was_changed = true;
            }
            cursor = m_over_element->css().get_cursor();
        }

        m_container->set_cursor(cursor.c_str());

        if(state_was_changed)
        {
            m_container->on_mouse_event(m_over_element, mouse_event_enter);
            return m_root->find_styles_changes(redraw_box);
        }

        return false;
    }

    bool document::on_lbutton_up(pixel_t /*x*/, pixel_t /*y*/, pixel_t /*client_x*/, pixel_t /*client_y*/,
                                 const std::function<void(const position&)>& redraw_box)
    {
        invalidate_paint();
        if(!m_root || !m_root_render)
        {
            return false;
        }
        if(m_over_element)
        {
            if(m_over_element->on_lbutton_up(m_active_element == m_over_element))
            {
                return m_root->find_styles_changes(redraw_box);
            }
        }
        return false;
    }

    bool document::on_button_cancel(const std::function<void(const position&)>& redraw_box)
    {
        invalidate_paint();
        m_active_element = nullptr;
        return on_mouse_leave(redraw_box);
    }

    void document::get_fixed_boxes(position::vector& fixed_boxes)
    {
        fixed_boxes = m_fixed_boxes;
    }

    void document::add_fixed_box(const position& pos)
    {
        m_fixed_boxes.push_back(pos);
    }

    bool document::media_changed()
    {
        invalidate_paint();
        container()->get_media_features(m_media);
        m_rebuild_reason.clear(); // Telegram (VENDOR.md edit 73)
        if(update_media_lists(m_media))
        {
            m_rebuild_reason = "media";
#if 0
            m_root->refresh_styles();
#else
            refresh_all_styles(); // Telegram (VENDOR.md edit 21)
#endif
            m_root->compute_styles();
            // The set of rendered elements can change across a media breakpoint
            // (e.g. display:none <-> block on responsive nav/hero blocks). The render
            // tree is built once in createFromString() from the computed display values,
            // so rebuild it here to add/remove render items for elements whose display
            // just changed; otherwise a newly-shown element keeps no render item and
            // never lays out (it collapses to zero).
            replace_root_render(); // Telegram (VENDOR.md edit 74)
            report_replacements();
            return true;
        }
        return false;
    }

    // Telegram: the media features, and the viewport units computed from them, follow the container's
    // viewport. createFromString reads them once, at parse, when the container may not know its width yet
    // (LHDocument's is 0 until the first layout), and nothing reads them again, so every
    // @media width query and vw length was resolved against 0. The host calls this after it sets the viewport
    // a layout is measured against. When the viewport moved, the media lists are applied again, and styles
    // and the render tree are rebuilt as media_changed() does when a query flipped or the document resolved
    // a viewport unit (those turn into pixels while styles compute, and the style-sharing cache keeps
    // computed values, so it is emptied first).
    bool document::viewport_changed()
    {
        if(!m_root)
        {
            return false;
        }
        media_features media;
        container()->get_media_features(media);
        if(media.width.value() == m_media.width.value() && media.height.value() == m_media.height.value())
        {
            return false;
        }
        m_media = media;
        const bool flipped = update_media_lists(m_media);
        m_rebuild_reason.clear(); // Telegram (VENDOR.md edit 73)
        if(!flipped && !m_viewport_units)
        {
            return false;
        }
        m_rebuild_reason = flipped ? "media" : "viewport";
        invalidate_paint();
        m_share_cache.clear();
#if 0
        m_root->refresh_styles();
#else
        refresh_all_styles(); // Telegram (VENDOR.md edit 21)
#endif
        m_root->compute_styles();
        replace_root_render(); // Telegram (VENDOR.md edit 74)
        report_replacements();
        return true;
    }

    bool document::lang_changed()
    {
        invalidate_paint();
        if(!m_media_lists.empty())
        {
            std::string culture;
            container()->get_language(m_lang, culture);
            if(!culture.empty())
            {
                m_culture = m_lang + '-' + culture;
            } else
            {
                m_culture.clear();
            }
#if 0
            m_root->refresh_styles();
#else
            refresh_all_styles(); // Telegram (VENDOR.md edit 21)
#endif
            m_root->compute_styles();
            return true;
        }
        return false;
    }

    // Apply media features (determine which selectors are active).
    bool document::update_media_lists(const media_features& features)
    {
        invalidate_paint();
        bool update_styles = false;
        for(auto& media_list : m_media_lists)
        {
            if(media_list->apply_media_features(features))
            {
                update_styles = true;
            }
        }
        return update_styles;
    }

    void document::add_media_list(const media_query_list_list::ptr& list)
    {
        if(list && !contains(m_media_lists, list))
        {
            m_media_lists.push_back(list);
        }
    }

    void document::fix_tables_layout()
    {
        invalidate_paint();
        const std::size_t limit = m_tabular_elements.size() * 8 + 64;
        std::size_t       processed = 0;
        for(const auto& el_ptr : m_tabular_elements)
        {
            if(++processed > limit)
            {
                break;
            }
            switch(el_ptr->src_el()->css().get_display())
            {
            case display_inline_table:
            case display_table:
                fix_table_children(el_ptr, display_table_row_group, "table-row-group");
                break;
            case display_table_footer_group:
            case display_table_row_group:
            case display_table_header_group:
                {
                    auto parent = el_ptr->parent();
                    if(parent)
                    {
                        if(parent->src_el()->css().get_display() != display_inline_table)
                        {
                            fix_table_parent(el_ptr, display_table, "table");
                        }
                    }
                    fix_table_children(el_ptr, display_table_row, "table-row");
                }
                break;
            case display_table_row:
                fix_table_parent(el_ptr, display_table_row_group, "table-row-group");
                fix_table_children(el_ptr, display_table_cell, "table-cell");
                break;
            case display_table_cell:
                fix_table_parent(el_ptr, display_table_row, "table-row");
                break;
            // TODO: make table layout fix for table-caption, table-column etc. elements
            case display_table_caption:
            case display_table_column:
            case display_table_column_group:
            default:
                break;
            }
        }
        // Telegram (VENDOR.md edit 85): the list is this pass's alone. Kept, it held the items init() replaces after it,
        // and with them the elements under them: a replaced text's pieces stayed alive.
        m_tabular_elements.clear();
    }

    void document::fix_table_children(const std::shared_ptr<render_item>& el_ptr, style_display disp,
                                      const char* disp_str)
    {
        std::list<std::shared_ptr<render_item>> tmp;
        auto                                    first_iter = el_ptr->children().begin();
        auto                                    cur_iter   = el_ptr->children().begin();

        auto flush_elements = [&]() {
            element::ptr annon_tag = std::make_shared<html_tag>(el_ptr->src_el(), std::string("display:") + disp_str);
            std::shared_ptr<render_item> annon_ri;
            if(annon_tag->css().get_display() == display_table_cell)
            {
                annon_tag->set_tagName("table_cell");
                annon_ri = std::make_shared<render_item_block>(annon_tag);
            } else if(annon_tag->css().get_display() == display_table_row)
            {
                annon_ri = std::make_shared<render_item_table_row>(annon_tag);
            } else
            {
                annon_ri = std::make_shared<render_item_table_part>(annon_tag);
            }
            for(const auto& el : tmp)
            {
                annon_ri->add_child(el);
            }
            // add annon item as tabular for future processing
            add_tabular(annon_ri);
            annon_ri->parent(el_ptr);
            first_iter = el_ptr->children().insert(first_iter, annon_ri);
            cur_iter   = std::next(first_iter);
            while(cur_iter != el_ptr->children().end() && (*cur_iter)->parent() != el_ptr)
            {
                cur_iter = el_ptr->children().erase(cur_iter);
            }
            first_iter = cur_iter;
            tmp.clear();
        };

        while(cur_iter != el_ptr->children().end())
        {
            if((*cur_iter)->src_el()->css().get_display() != disp)
            {
                if(!(*cur_iter)->src_el()->is_table_skip() || ((*cur_iter)->src_el()->is_table_skip() && !tmp.empty()))
                {
                    if(disp != display_table_row_group ||
                       (*cur_iter)->src_el()->css().get_display() != display_table_caption)
                    {
                        if(tmp.empty())
                        {
                            first_iter = cur_iter;
                        }
                        tmp.push_back((*cur_iter));
                    }
                }
                cur_iter++;
            } else if(!tmp.empty())
            {
                flush_elements();
            } else
            {
                cur_iter++;
            }
        }
        if(!tmp.empty())
        {
            flush_elements();
        }
    }

    void document::fix_table_parent(const std::shared_ptr<render_item>& el_ptr, style_display disp,
                                    const char* disp_str)
    {
        auto parent = el_ptr->parent();

        if(parent->src_el()->css().get_display() != disp)
        {
            auto this_element = std::find_if(parent->children().begin(), parent->children().end(),
                                             [&](const std::shared_ptr<render_item>& el) { return el == el_ptr; });
            if(this_element != parent->children().end())
            {
                style_display el_disp = el_ptr->src_el()->css().get_display();
                auto          first   = this_element;
                auto          last    = this_element;
                auto          cur     = this_element;

                // find first element with same display
                while(true)
                {
                    if(cur == parent->children().begin())
                    {
                        break;
                    }
                    cur--;
                    if((*cur)->src_el()->is_table_skip() || (*cur)->src_el()->css().get_display() == el_disp)
                    {
                        first = cur;
                    } else
                    {
                        break;
                    }
                }

                // find last element with same display
                cur = this_element;
                while(true)
                {
                    cur++;
                    if(cur == parent->children().end())
                    {
                        break;
                    }

                    if((*cur)->src_el()->is_table_skip() || (*cur)->src_el()->css().get_display() == el_disp)
                    {
                        last = cur;
                    } else
                    {
                        break;
                    }
                }

                // extract elements with the same display and wrap them with anonymous object
                element::ptr annon_tag =
                    std::make_shared<html_tag>(parent->src_el(), std::string("display:") + disp_str);
                std::shared_ptr<render_item> annon_ri;
                if(annon_tag->css().get_display() == display_table ||
                   annon_tag->css().get_display() == display_inline_table)
                {
                    annon_ri = std::make_shared<render_item_table>(annon_tag);
                } else if(annon_tag->css().get_display() == display_table_row)
                {
                    annon_ri = std::make_shared<render_item_table_row>(annon_tag);
                } else
                {
                    annon_ri = std::make_shared<render_item_table_part>(annon_tag);
                }
                std::for_each(first, std::next(last, 1),
                              [&annon_ri](std::shared_ptr<render_item>& el) { annon_ri->add_child(el); });
                first = parent->children().erase(first, std::next(last));
                parent->children().insert(first, annon_ri);
                add_tabular(annon_ri);
                annon_ri->parent(parent);
            }
        }
    }

    void document::append_children_from_string(element& parent, const char* str, bool replace_existing)
    {
        invalidate_paint();
        // parent must belong to this document
        if(parent.get_document().get() != this)
        {
            return;
        }

        GumboOptions opts = kGumboDefaultOptions;
        // This is require to prevent creating html, head, body tags around the fragment
        // Although Gumbo always creates html tag anyway. We have to ignore it in create_node.
        opts.fragment_context = GUMBO_TAG_BODY;
        // parse document into GumboOutput
        GumboOutput* output = gumbo_parse_with_options(&opts, str, strlen(str));

        // Create litehtml::elements.
        elements_list child_elements;
        // Create elements excluding the root node
        create_node(output->root, child_elements, true, false);

        // Destroy GumboOutput
        gumbo_destroy_output(&kGumboDefaultOptions, output);

        auto parent_render = parent.get_render_item();

        if(replace_existing)
        {
            parent.clearRecursive();
            parent_render->children().clear();
        }

        // Let's process created elements tree
        for(const auto& child : child_elements)
        {
            // Add the child element to parent
            parent.appendChild(child);

            // apply master CSS
            child->apply_stylesheet(m_master_css);

            // parse elements attributes
            child->parse_attributes();

            // Apply parsed styles.
            child->apply_stylesheet(m_styles);

            // Apply user styles if any
            child->apply_stylesheet(m_user_css);

            // Initialize m_css
            child->compute_styles();

            // Finally initialize elements
            if(parent_render)
            {
                auto child_render = child->create_render_item(parent_render);
                if(child_render)
                {
                    child_render = child_render->init();
                    parent_render->add_child(child_render);
                }
            }
        }
        // Now the m_tabular_elements is filled with tabular elements.
        // We have to check the tabular elements for missing table elements
        // and create the anonymous boxes in visual table layout
        fix_tables_layout();
    }

    void document::dump(dumper& cout)
    {
        if(m_root_render)
        {
            m_root_render->dump(cout);
        }
    }

} // namespace litehtml
