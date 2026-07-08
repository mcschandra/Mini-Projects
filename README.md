# WhatsApp Reminder Automation

An automated reminder that sends WhatsApp messages directly from an Excel spreadsheet using Playwright and Microsoft Edge.

## Overview

This project allows you to send bulk reminders to WhatsApp contacts by reading contact information and message details from an Excel file. The bot automates the process of opening WhatsApp Web, navigating to each contact, and sending customized messages.

## Features

- 🤖 **Automated WhatsApp Messaging**: Send bulk reminders directly through WhatsApp Web
- 📊 **Excel Integration**: Read contact and reminder data from `reminders.xlsx`
- 🔐 **Session Persistence**: Stores WhatsApp login session to avoid repeated QR code scanning
- ⏱️ **Human-like Behavior**: Random delays between actions to mimic natural user behavior
- 🌐 **Multilingual Support**: Supports messages in any language (example includes Telugu)
- 🎯 **Focused Window Management**: Automatically brings the browser window to focus for reliable interaction

## Requirements

- Python 3.8+
- Microsoft Edge browser (or Google Chrome)
- Required Python packages:
  - `playwright`
  - `openpyxl`

## Installation

1. **Install dependencies**:
   ```bash
   pip install playwright openpyxl
   ```

2. **Install Playwright browsers**:
   ```bash
   playwright install
   ```

3. **Prepare your Excel file** (`reminders.xlsx`):
   - Create a spreadsheet with the following columns:
     - **A**: Date
     - **B**: Name
     - **C**: Amount
     - **E**: Duration
     - **F**: Interest
     - **G**: Total
     - **H**: Phone (WhatsApp phone number with country code. dont insert + symbol in country code, e.g., `911234567890`)

## Configuration

Edit the following variables in the script:

```python
XL_FILE = "reminders.xlsx"         # Path to your Excel file
USER_DATA_DIR = "./wp_edge_session" # Session storage directory
EDGE_PATH = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"  # Edge installation path
```

### Browser Selection

By default, the script uses **Microsoft Edge**. To use **Google Chrome** instead, uncomment the Chrome path:

```python
# EDGE_PATH = r"C:\Program Files\Google\Chrome\Application\chrome.exe"
```

## Usage

1. **First Run Setup**:
   - Run the script: `python whatsapp_reminder_bot.py`
   - When prompted, scan the QR code to log into WhatsApp Web
   - The session will be saved for future runs

2. **Subsequent Runs**:
   - Simply run the script again
   - It will use the saved session (no need to log in again)

3. **Customize Your Message**:
   - Edit the `message` variable in the script to change the reminder text
   - The example uses Telugu language; modify as needed

## Files
- **`whatsapp_reminder.py`**: Main file
- **`reminders.xlsx`**: excel file with data

## How It Works

1. Launches Microsoft Edge and opens WhatsApp Web
2. Reads the Excel file containing reminder data
3. For each phone number with valid data:
   - Constructs a personalized message with details from the spreadsheet
   - Navigates to the WhatsApp chat with that contact
   - Sends the message automatically
4. Implements random delays to avoid detection and ensure reliability

## Example Excel Structure

| Date | Name | Amount | Duration | Interest | Total | Phone |
|------|------|--------|----------|----------|-------|-------|
| 2024-01-15 | John | 5000 | 12 months | 500 | 5500 | 919876543210 |
| 2024-01-20 | Sarah | 10000 | 6 months | 800 | 10800 | 918765432109 |

## Important Notes

⚠️ **Security & Compliance**:
- Use responsibly and in compliance with WhatsApp's Terms of Service
- Do not use for spam or unsolicited messages
- Ensure you have consent from all recipients
- WhatsApp may rate-limit or block accounts sending bulk automated messages

⚠️ **Browser Requirements**:
- The script must run on a Windows system with Microsoft Edge or Chrome installed
- The browser window must remain visible and focused during execution
- Internet connection is required

## Troubleshooting

| Issue | Solution |
|-------|----------|
| QR code doesn't appear | Check internet connection and try again |
| Messages not sending | Verify phone numbers include country code (+XX) |
| Excel file not found | Ensure `reminders.xlsx` is in the same directory as the script |
| Timeout errors | Increase the `timeout` values in wait selectors |
| Browser not opening | Verify Edge/Chrome path is correct in configuration |

## License

Personal project for automation purposes.

## Author

Created by mcschandra
