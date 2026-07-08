import os
import random
import asyncio
from playwright.async_api import async_playwright
import urllib.parse
from openpyxl import load_workbook

# --- CONFIGURATION ---
XL_FILE = "reminders.xlsx"         # Path to your excel file
USER_DATA_DIR = "./wp_edge_session" # Stores your WhatsApp login session specifically for Edge

# Dynamic detection for Microsoft Edge on Windows
EDGE_PATH = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"

async def send_reminders():
    if not os.path.exists(XL_FILE):
        print(f"Error: The file '{XL_FILE}' was not found.")
        return

    async with async_playwright() as p:
        print("Launching Microsoft Edge... Please wait.")
        
        # Launching Edge explicitly using your local installation path
        context = await p.chromium.launch_persistent_context(
            USER_DATA_DIR,
            executable_path=EDGE_PATH, 
            headless=False,
            args=["--start-maximized"] # Forces the window to open full screen
        )
        page = await context.new_page()

        # Initial check/login phase
        print("Opening WhatsApp Web...")
        await page.goto("https://web.whatsapp.com/")
        
        # FORCE FOCUS: Pulls the window to the front of your screen automatically
        await page.bring_to_front()
        
        print("\n[ACTION REQUIRED] If you aren't logged in, please scan the QR code now.")
        
        try:
            # Wait until WhatsApp fully loads the interface
            await page.wait_for_selector('div[contenteditable="true"]', timeout=120000)
            print("Successfully authenticated!\n")
        except Exception:
            print("Timeout waiting for WhatsApp Web to load.")
            await context.close()
            return

        # Read and process the Excel file
        try:
            workbook = load_workbook('reminders.xlsx', data_only=True)
            worksheet = workbook.active
            
            # Skip header row and iterate through data rows
            for row_idx, row in enumerate(worksheet.iter_rows(min_row=2, values_only=False), start=2):
                # Get cell values
                Date = worksheet[f'A{row_idx}'].value or ''
                Name = worksheet[f'B{row_idx}'].value or ''
                Amount = worksheet[f'C{row_idx}'].value or ''
                #Roi = worksheet[f'D{row_idx}'].value or ''
                Duration = worksheet[f'E{row_idx}'].value or ''
                Interest = worksheet[f'F{row_idx}'].value or ''
                Total = worksheet[f'G{row_idx}'].value or ''
                phone = worksheet[f'H{row_idx}'].value or ''
                
                # Convert to string and strip whitespace
                Name = str(Name).strip()
                Date = str(Date).strip()
                Amount = str(Amount).strip()
                #Roi = str(Roi).strip()
                Duration = str(Duration).strip()
                Interest = str(Interest).strip()
                Total = str(Total).strip()
                phone = str(phone).strip()

                if not phone:
                    continue

                message = f"నమస్కారం {Name},\n మీ రుణం వివరాలు \n తీసుకున్న తేదీ: {Date}\n అసలు: RS.{Amount}\n గడిచిన సమయం: {Duration}\n వడ్డీ: RS.{Interest}\n మొత్తం: RS.{Total} \n దయచేసి మీ రుణాన్ని వీలు అయినంత త్వరగా చెల్లించండి \n  ధన్యవాదాలు --- చంద్ర శేఖర్."
                encoded_msg = urllib.parse.quote(message)
                chat_url = f"https://web.whatsapp.com/send?phone={phone}&text={encoded_msg}"
                
                print(f"Processing reminder for {Name} ({phone})...")
                
                try:
                    await page.goto(chat_url)
                    
                    # Force window focus again after navigating to a new URL
                    await page.bring_to_front()
                    
                    # Wait for the chat text box to become active instead of just the send button.
                    # This ensures the page elements are physically interactable.
                    chat_box = await page.wait_for_selector('div[contenteditable="true"]', timeout=35000)
                    
                    # Human-like delay
                    await asyncio.sleep(random.uniform(2.0, 4.0))
                    
                    # Click the text box explicitly via script to ensure focus is inside the input area
                    await chat_box.click()
                    
                    # Instead of relying on the visually shifting send icon, we press 'Enter' directly on the text box
                    await chat_box.press("Enter")
                    print(f"✅ Success: Reminder sent to {Name}.")
                    
                    # Wait to ensure it uploads before jumping to the next link
                    await asyncio.sleep(random.uniform(4.0, 6.0))

                except Exception as e:
                    print(f"❌ Failed: Could not send message to {Name}. Error: {e}")
                    await asyncio.sleep(4)
        
        except Exception as e:
            print(f"Error reading Excel file: {e}")
        
        finally:
            if 'workbook' in locals():
                workbook.close()

        print("\nAll tasks completed. Closing Edge.")
        await context.close()

if __name__ == "__main__":
    asyncio.run(send_reminders())