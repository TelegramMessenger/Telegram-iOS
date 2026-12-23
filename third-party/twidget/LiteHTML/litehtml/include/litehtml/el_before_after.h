#ifndef LITEHTML_EL_BEFORE_AFTER_H
#define LITEHTML_EL_BEFORE_AFTER_H

#include "html_tag.h"

namespace litehtml
{
    class el_before_after_base : public html_tag
    {
      public:
        el_before_after_base(const std::shared_ptr<document>& doc, bool before);

        void add_style(const style& style) override;
        ~el_before_after_base() override; // Telegram (VENDOR.md edit 19)
        // Telegram (VENDOR.md edit 78): whether its content holds counter() or counters().
        bool reads_counters() const { return m_reads_counters; }
        // Telegram (VENDOR.md edit 115): what its last content declaration asked for, before a cap cut it: each text
        // add_text was handed (attr(), counter() and counters() resolved) and each function, in order.
        const std::string& requested_content() const { return m_requested_content; }
        // Telegram (VENDOR.md edit 120): the sheet whose matching pass made it (0 master, 1 author, 2 user; 0 when made
        // outside a pass). A build makes it in that pass, so a positional pseudo-class counts it from that pass on.
        int  made_in_sheet() const { return m_made_in_sheet; }
        void set_made_in_sheet(int sheet) { m_made_in_sheet = sheet; }

      private:
        bool               m_reads_counters = false;
        int                m_made_in_sheet  = 0; // edit 120
        std::string        m_requested_content; // edit 115
        void               add_text(const std::string& txt);
        void               add_function(const std::string& fnc, const std::string& params);
        static std::string convert_escape(const char* txt);
    };

    class el_before : public el_before_after_base
    {
      public:
        explicit el_before(const std::shared_ptr<document>& doc) :
            el_before_after_base(doc, true)
        {
        }
    };

    class el_after : public el_before_after_base
    {
      public:
        explicit el_after(const std::shared_ptr<document>& doc) :
            el_before_after_base(doc, false)
        {
        }
    };
} // namespace litehtml

#endif // LITEHTML_EL_BEFORE_AFTER_H
